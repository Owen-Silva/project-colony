extends RefCounted
## Lane exchange-start: the "Developed city" survival start (dev builds only; the title menu shows it when
## game/dev_build.gd says so). A citizens world that starts where a long game gets to: every card a chartered town can
## research is done (the space research too), a launch pad with power, at least one of every early buildable kind
## standing, the families' firms chartered (the
## citizens charter, so the Gov Economy tab is open) and the stock exchange OPEN with a real history: the economy is
## run hour by hour (Econ.hour, the same code the game runs) until the exchange opens on its own rules
## (sim/econ/exchange.gd _ready), then AFTER_OPEN_DAYS more (its first listings and chart points).
## Not a sandbox: stocks are finite (SUPPLY_DAYS of food and inputs, within FILL_MAX_PCT of storage, put back after the econ years with the state reserve raised to them), no top-ups, building
## takes work again. Same seed = same city (no RNG of its own; placement scans in a fixed order).
##
## Population: the economy counts Colony.ECON_SCALE (5) citizens per colonist, so the exchange's 1,500-citizen bar
## is met by ~300 colonists; FAMILIES builds 420 (2,100 citizens), and the quick history makes up the citizens who leave
## until the exchange opens (_refill), so no seed falls under the bar first.

const Defs = preload("res://sim/defs.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const DE = preload("res://sim/econ/defs_econ.gd")
const Families = preload("res://sim/families.gd")
const Pad = preload("res://sim/space/pad.gd")

const START_CITY := "city"
const FAMILIES := 120                # x the pattern below = 420 colonists = 2,100 econ citizens (the ~2,000 reference
                                     # town, well over the exchange's 1,500)
const FAMILY_PATTERN := [[2, 1, 0], [2, 2, 0], [3, 1, 1], [2, 0, 0], [2, 1, 1], [3, 0, 0]]   # adults, children, elders
const STONE_HOUSE_EVERY := 6         # one family in six lives in a stone house, the rest in houses
const SHELTERS := 2                  # spare beds (and the kind is built)
## [kind, count, near]: near = "home" | "forest" | "rock" | "bush" | "deposit". Homes come from FAMILIES (see _plan).
const PLAN := [
	["town_hall", 1, "home"], ["research_hut", 1, "home"], ["campfire", 3, "home"], ["well", 4, "home"],
	["storage", 8, "home"],
	["farm", 14, "home"], ["forager", 4, "bush"], ["ranch", 3, "home"], ["woodcutter", 7, "forest"],
	["quarry", 4, "rock"], ["sawmill", 4, "home"], ["mill", 3, "home"], ["bakery", 4, "home"], ["weaver", 3, "home"],
	["mason", 3, "home"],
	["mine", 2, "deposit"], ["smelter", 1, "home"], ["machine_shop", 1, "home"], ["coal_generator", 1, "home"],
	["wind_turbine", 2, "home"], ["power_pole", 4, "home"], ["barracks", 1, "home"],
	["warehouse", 64, "home"],     # room for the two weeks of stock (~56k) at under FILL_MAX_PCT full
]
## Army pieces go through the wall tool (Sim "wall" / "trap" commands, as a player would): [kind, length].
const DEFENCES := [["palisade", 4], ["stone_wall", 4], ["gate", 1], ["stone_gate", 1], ["tower", 1],
	["gun_turret", 1], ["spike_trap", 3]]
const SUPPLY_DAYS := 14              # finite stock: this many days of meals and of every workshop's input
const BUILD_GOODS := 300             # and this much of each building good (logs, stone, planks, ...)
const OPEN_MAX_DAYS := 240           # give up waiting for the exchange after this many econ days (20 econ years)
const AFTER_OPEN_DAYS := 6           # econ days run after the exchange opens (its first listings and chart points)
const FILL_MAX_PCT := 75             # the landing stock fills at most this much of storage (room for the first days' work)

## Build the city on a fresh citizens world (right after Sim.new_game, before tick 0). Returns
## {"placed", "missed": [kinds], "people", "households", "crew", "charter", "open_day", "econ_days", "ms": {...}}.
static func setup_new(sim, families: int = FAMILIES, run_econ: bool = true) -> Dictionary:
	var c = sim.colony
	var out := {"missed": [], "placed": 0, "ms": {}}
	if c.cit_host == null:
		out["charter"] = "the Developed city needs a citizens world"
		return out
	var t0 := Time.get_ticks_msec()
	c.sandbox = false
	c.instant_build = false
	# v0.2.1 (G4): the modern tree too, as the sandbox starts and /unlock_tech all (Tech.unlock_all(true)). The city's
	# era becomes 2 (Tech.ERA_2_NODES), so raids may reach the modern era once the world tier allows (Raids.raid_era_for).
	# No modern building is placed but the launch pad (_space, at the end): the econ run, the stock and the open-day
	# tuning stay as they were.
	c.tech.unlock_all(true)
	# 1. Every building as a site (families land next, on the walkways left free).
	var sites: Array = []          # [id, kind]
	var cursor := {}               # near key -> the ring the last spot was found on (scans resume there)
	for step in _plan(families):
		var kind: String = step[0]
		var near_key: String = step[2]
		var near: Vector2i = c.home
		if near_key in ["forest", "rock", "bush"]:
			near = Sandbox._nearest(sim, near_key, c.home)
		for _n in int(step[1]):
			var key := near_key + "/" + str(Defs.bdef(kind).size.x)
			var p := _spot(sim, kind, near, int(cursor.get(key, 2)), near_key == "deposit")
			if p.x < 0 and near != c.home:
				p = _spot(sim, kind, c.home, 2, false)
			if p.x < 0:
				out.missed.append(kind)
				continue
			cursor[key] = p.z
			var id: int = c.place_checked(kind, p.x, p.y)
			if id == 0:
				out.missed.append(kind)
				continue
			sites.append([id, kind])
	out.ms["place"] = Time.get_ticks_msec() - t0
	# 2. The people: FAMILIES families round the crate, on free walkable tiles nearest it.
	var t1 := Time.get_ticks_msec()
	var first: int = c.agents.size()
	var people := 0
	for f in families:
		var fp: Array = FAMILY_PATTERN[f % FAMILY_PATTERN.size()]
		people += int(fp[0]) + int(fp[1]) + int(fp[2])
	_add_people(sim, people)
	var groups: Array = []
	var i := first
	for f in families:
		var fp: Array = FAMILY_PATTERN[f % FAMILY_PATTERN.size()]
		var g: Array = []
		for ls in 3:
			for _k in int(fp[ls]):
				if i >= c.agents.size():
					break
				var a: Dictionary = c.agents[i]
				i += 1
				if ls != Families.ADULT:
					a["ls"] = ls
					a["born"] = DC.arrival_born(int(c.tick), ls, int(a.id), int(sim.seed))
				g.append(int(a.id))
		if not g.is_empty():
			groups.append(g)
	c.cit_host.land_town(groups)
	var cit = c.cit
	var hids: Array = []
	var free: Array = []
	for g in groups:
		hids.append(int(cit.household_of(int(g[0]))))
		var n := 0
		for aid in g:
			if Families.can_work(c.agent(int(aid))):
				n += 1
		free.append(n)
	# 3. Owners (homes in family order, workplaces to the family with the most free adults) and finished buildings.
	var home_i := 0
	var owner_of := {}
	for s in sites:
		var id: int = s[0]
		var kind: String = s[1]
		var fi := -1
		if DC.is_private(kind):
			if DC.is_home(kind):
				if home_i < hids.size():
					fi = home_i
					home_i += 1
			else:
				for k in free.size():
					if fi < 0 or int(free[k]) > int(free[fi]):
						fi = k
				free[fi] = maxi(0, int(free[fi]) - int(Defs.bdef(kind).get("cap", 0)))
				owner_of[id] = fi
		if fi >= 0:
			c.building(id)["own"] = int(hids[fi])
		c.debug_complete(id)
		out.placed = int(out.placed) + 1
	out.ms["people"] = Time.get_ticks_msec() - t1
	c.cit._rebuild_index()   # owners were written after the instant build had indexed each building as public (a load rebuilds it)
	# 4. Jobs (as the Developed town): families staff their own workplaces, the rest form the works crew.
	var busy := {}
	for b in c.buildings:
		if not owner_of.has(int(b.id)):
			continue
		var g: Array = groups[int(owner_of[int(b.id)])]
		var want := int(Defs.bdef(b.kind).get("cap", 0))
		for aid in g:
			if want <= 0:
				break
			if busy.has(int(aid)) or not Families.can_work(c.agent(int(aid))):
				continue
			cit.set_job(int(aid), DC.Job.BUILDING, int(b.id))
			busy[int(aid)] = true
			want -= 1
	var crew: Array = []
	for g in groups:
		for aid in g:
			if not busy.has(int(aid)) and Families.can_work(c.agent(int(aid))):
				crew.append(int(aid))
	cit.apply_command({"type": "cit_crew", "tick": int(sim.tick), "slots": mini(crew.size(), DC.CREW_SLOTS_MAX),
		"pay": DC.CREW_PAY_DEFAULT})
	for aid in crew:
		cit.set_job(int(aid), DC.Job.CREW, 0)
	for b in c.buildings:
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if b.done and cap > 0:
			c.set_workers(int(b.id), cap)
	# 5. Defences through the wall tool (paid from the stock like a player's; the stock is set after).
	_stock_to(sim, _supply(sim, people, owner_of), true)
	out.missed.append_array(_defences(sim))
	# 6. The finite stock: SUPPLY_DAYS of meals and workshop inputs, BUILD_GOODS of each building good; each family
	#    gets its own meals and its workshops' inputs out of it (ledger moves, as the Developed town).
	var want_stock := _supply(sim, people, owner_of)
	_fit(sim, want_stock)
	_stock_to(sim, want_stock, false)
	out["want"] = want_stock
	var meals_day: int = Defs.DAY_TICKS / Defs.EAT_INTERVAL
	for fi in groups.size():
		cit.transfer(0, int(hids[fi]), Defs.Res.FOOD, meals_day * Sandbox.TOWN_FOOD_DAYS * (groups[fi] as Array).size())
	cit.log_line("Developed city: %d families, %d people, %d buildings" % [groups.size(), people, out.placed])
	out["people"] = people
	out["households"] = groups.size()
	out["crew"] = crew.size()
	# 7. The charter (the citizens charter: family firms go private) and the economy's years up to the exchange.
	var t2 := Time.get_ticks_msec()
	out["charter"] = Sandbox.charter(sim, 0)
	out.ms["charter"] = Time.get_ticks_msec() - t2
	out["open_day"] = -1
	out["econ_days"] = 0
	if run_econ and String(out.charter) == "":
		var t3 := Time.get_ticks_msec()
		var r := run_to_open(sim)
		out["open_day"] = r.open_day
		out["econ_days"] = r.days
		_restock(sim, want_stock)
		out.ms["econ"] = Time.get_ticks_msec() - t3
	_space(sim, out)
	out.ms["total"] = Time.get_ticks_msec() - t0
	return out

## Lane space-test: "every tech" in a game with space in it: every card a chartered town can research is done (levels 6 and 7
## stay shut, as in every world but a sandbox), and a launch pad stands with four coal generators beside it. After the
## econ years, so those run as they always did.
const PAD_GENERATORS := 4
static func _space(sim, out: Dictionary) -> void:
	var c = sim.colony
	if not c.tech.levels_on:
		return
	for n in c.tech.nodes():
		if c.tech.node_open(String(n.id)):
			c.tech.unlock(String(n.id))
	var pad: int = _raise(sim, out, "launch_pad", c.home, 2)
	if pad == 0:
		return
	var b: Dictionary = c.building(pad)
	var pole: int = _raise(sim, out, "power_pole", c.center(b), 3)
	if pole != 0:
		var at: Dictionary = c.building(pole)
		for _i in PAD_GENERATORS:
			_raise(sim, out, "coal_generator", Vector2i(at.x, at.y), 1)
	c.set_workers(pad, int(Defs.bdef("launch_pad").cap))

## One finished public building at the first spot near `near`, with its workers. -> its id, 0 = no room
static func _raise(sim, out: Dictionary, kind: String, near: Vector2i, ring: int) -> int:
	var p := _spot(sim, kind, near, ring, false)
	var id: int = sim.colony.place_checked(kind, p.x, p.y) if p.x >= 0 else 0
	if id == 0:
		out.missed.append(kind)
		return 0
	sim.colony.debug_complete(id)
	sim.colony.set_workers(id, int(Defs.bdef(kind).get("cap", 0)))
	out.placed = int(out.placed) + 1
	return id

## Run econ hours until the exchange has been open AFTER_OPEN_DAYS days (or OPEN_MAX_DAYS pass). `each_day`, when
## valid, is called with (econ, day) after every econ day. Returns {"open_day": d or -1, "days": days run}.
static func run_to_open(sim, each_day: Callable = Callable(), max_days: int = OPEN_MAX_DAYS) -> Dictionary:
	var e = sim.colony.econ
	var full: int = e.households.pop_total()
	var open_day := -1
	var days := 0
	while days < max_days:
		for _h in DE.HOURS_PER_DAY:
			e.hour(sim)
		days += 1
		if each_day.is_valid():
			each_day.call(e, days)
		if open_day < 0 and e.exchange.is_open:
			open_day = days
		if open_day >= 0 and days - open_day >= AFTER_OPEN_DAYS:
			break
		if open_day < 0 and days % DE.QUARTER_DAYS == 0:
			_refill(e.households, full)
	return {"open_day": open_day, "days": days}

## The quick history runs only the economy's hours, so nobody is born and nobody settles as in a town that is lived in,
## while the economy's own leavers still go. A city whose people were out of work for a while kept shrinking: seed 4243
## went from 2,080 citizens to under the exchange's 1,500 and never opened. So at the end of each quarter, until the
## exchange opens, the lost ones are made up, by the same way the host's settlers arrive. `host_pop` stays the host's own
## count, or the next day's sync would send them off again.
static func _refill(hh, full: int) -> void:
	var lost: int = full - hh.pop_total()
	if lost <= 0 or hh.host_pop < 0:
		return
	var seen: int = hh.host_pop
	hh.host_sync(seen + lost, hh.beds)
	hh.host_pop = seen

## After the econ years the state office has sold the stock above its charter reserve (2 per colonist) into the
## market and the rest went to public services, so the city would land with no logs, stone or planks and under a
## day of food. Put the finite stock back (the same SUPPLY_DAYS / BUILD_GOODS as step 6) and raise the reserve to
## it, so the state keeps it instead of selling it on (a player can lower it on the Stockpile tab).
## Lane space-test: not for what the workshops and the pad use up. None of them draws a good down past the state's
## reserve (HostColony.avail_for), so with all the coal reserved nobody carried any to the generators, and with all the
## iron ore, wool, flour ... reserved those workshops stood still beside a full store. Such a good keeps the charter's own
## reserve, as in a player's town. Meals and building materials stay reserved (Government.reserve_kept: none and at most
## one building's worth of those is held back from the workshops).
static func _restock(sim, want: Array) -> void:
	_stock_to(sim, want, false)
	var g = sim.colony.econ.gov
	var used := _used_up()
	for r in Defs.RES_COUNT:
		if g._is_bres(r) or int(Defs.MEAL_VALUE[r]) > 0 or not used.has(r):
			g.reserve[r] = maxi(int(g.reserve[r]), int(want[r]))

## Every good some workshop, generator or launch pad takes in (a player can build each kind here), ascending.
static func _used_up() -> Array:
	var rows: Array = []
	var kinds: Array = []
	for cat in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_MODERN, Defs.BUILDINGS_JOBS, Defs.BUILDINGS_LEVELS]:
		kinds.append_array(cat.keys())
	for kind in kinds:
		var d: Dictionary = Defs.bdef(String(kind))
		if d.has("recipe"):
			rows.append([int(d.recipe["in"]), 1])
		if d.has("craft"):
			rows.append_array(d.craft.ins)
			rows.append_array(d.craft.get("opt", []))
		for rc in d.get("crafts", []):
			rows.append_array(rc["in"])
	for st in Pad.STEPS:
		rows.append_array(st["in"])
	var out: Array = []
	for e in rows:
		if not out.has(int(e[0])):
			out.append(int(e[0]))
	out.sort()
	return out

## Every kind the plan builds: homes for `families` (stone houses for one in STONE_HOUSE_EVERY), shelters, PLAN.
static func _plan(families: int) -> Array:
	var stone := families / STONE_HOUSE_EVERY
	var out: Array = [PLAN[0], ["stone_house", stone, "home"], ["house", families - stone, "home"],
		["shelter", SHELTERS, "home"]]
	for k in range(1, PLAN.size()):
		out.append(PLAN[k])
	return out

## A spot for `kind` near `near` with a free walkway ring round the footprint, scanning rings r0.. out to the colony
## radius; deposit = only footprints on an ore or coal deposit. Vector3i(x, y, ring), x = -1 when none.
static func _spot(sim, kind: String, near: Vector2i, r0: int, deposit: bool) -> Vector3i:
	var sz: Vector2i = Defs.bdef(kind).size
	var w = sim.world
	for r in range(maxi(1, r0), Defs.COLONY_RADIUS):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				if deposit and w.deposit_id_at(x, y) < 0:
					continue
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if w.blocked.has(Defs.tkey(x + rx, y + ry)) or not w.passable(x + rx, y + ry):
							ok = false
							break
					if not ok:
						break
				if ok and sim.placement_error(kind, x, y) == "":
					return Vector3i(x, y, r)
	return Vector3i(-1, -1, 0)

## n new colonists on the free walkable tiles nearest the crate (Colony.add_colonists only reaches ring 8).
## v0.2.1 Bug 14: only on tiles joined to the crate (Colony.crate_reach) while any are left; before, the ring fill put
## people on the far-bank sand strip and in pockets between the sites, where every path failed and they stood in
## north-south columns for good. The old rule only for any still short.
static func _add_people(sim, n: int) -> void:
	var c = sim.colony
	var w = sim.world
	var taken := {}
	for a in c.agents:
		taken[c._agent_tile(a)] = true
	var placed := 0
	for pass_no in 2:
		for r in range(1, Defs.COLONY_RADIUS):
			for oy in range(-r, r + 1):
				for ox in range(-r, r + 1):
					if placed >= n:
						return
					if maxi(absi(ox), absi(oy)) != r:
						continue
					var p := Vector2i(posmod(c.home.x + ox, Defs.WORLD_W), c.home.y + oy)
					if taken.has(p) or not w.passable(p.x, p.y) or w.blocked.has(Defs.tkey(p.x, p.y)):
						continue
					if pass_no == 0 and not c.crate_reach(p, Defs.COLONY_RADIUS + 1):
						continue
					taken[p] = true
					c.agents.append(c._new_agent(p))
					c.cit_host.added(c.agents[-1], 0)
					placed += 1

## The finite stock wanted: SUPPLY_DAYS of meals for `people` and of each owned workshop's input at full staff,
## BUILD_GOODS of every other good.
static func _supply(sim, people: int, owner_of: Dictionary) -> Array:
	var c = sim.colony
	var want: Array = []
	want.resize(Defs.RES_COUNT)
	want.fill(BUILD_GOODS)
	want[Defs.Res.FOOD] = Defs.DAY_TICKS / Defs.EAT_INTERVAL * SUPPLY_DAYS * people
	var inputs := {}
	for b in c.buildings:
		if not owner_of.has(int(b.id)):
			continue
		var u: Array = DC.UNITS_DAY.get(String(b.kind), [])
		if u.size() == 4 and int(u[2]) >= 0:
			inputs[int(u[2])] = int(inputs.get(int(u[2]), 0)) + int(u[3]) * int(Defs.bdef(b.kind).get("cap", 0))
	for r in inputs:
		want[r] = maxi(int(want[r]), int(inputs[r]) * SUPPLY_DAYS)
	return want

## Shrink the workshop inputs above BUILD_GOODS (food and building goods stay) so the whole stock fits in
## FILL_MAX_PCT of storage: a full store stops gathering and production. With the PLAN's warehouses it already fits.
static func _fit(sim, want: Array) -> void:
	var room: int = sim.colony.capacity() * FILL_MAX_PCT / 100
	var total := 0
	var extra := 0
	for r in Defs.RES_COUNT:
		total += int(want[r])
		if r != Defs.Res.FOOD:
			extra += maxi(0, int(want[r]) - BUILD_GOODS)
	if total <= room or extra == 0:
		return
	var keep := maxi(0, extra - (total - room))
	for r in Defs.RES_COUNT:
		if r != Defs.Res.FOOD and int(want[r]) > BUILD_GOODS:
			want[r] = BUILD_GOODS + (int(want[r]) - BUILD_GOODS) * keep / extra

## Set the colony stock to `want` (x10 when `plenty`, for the wall tool) and the public ledger with it.
static func _stock_to(sim, want: Array, plenty: bool) -> void:
	var c = sim.colony
	var cit = c.cit
	for r in Defs.RES_COUNT:
		var to: int = int(want[r]) * (10 if plenty else 1)
		# The ledger's own total (public + family claims), not c.stock: the wall tool pays straight from c.stock
		# (sim/army/walls.gd place_paid), so after _defences the two differ by the walls' cost.
		var led: int = int(cit.pub[r])
		for h in cit.hh.ids():
			led += int(cit.hh.claim(h, r))
		if int(cit._mk_state) != 0:     # a market day's escrow counts too (as check_ledger)
			for i in cit._mk_ids.size():
				led += int(cit._mk_escrow[i * DC.RES + r])
		# Lane econ-food: only the public share can shrink. After the charter the families own the food they bought
		# (Citizens.pantry_add); it stays theirs and in store.
		to = maxi(to, led - int(cit.pub[r]))
		if to > led:
			cit.deposit(0, r, to - led)
		elif to < led:
			cit.take(0, r, led - to)
		c.stock[r] = to

## One of every army piece: short runs on open ground east of the city, through the Sim's wall / trap commands.
## Returns the kinds that could not be placed.
static func _defences(sim) -> Array:
	var c = sim.colony
	var missed: Array = []
	for d in DEFENCES:
		var kind: String = d[0]
		var n: int = d[1]
		var at := _open_run(sim, n)
		if at.x < 0:
			missed.append(kind)
			continue
		var cmd := {"type": "trap" if kind == "spike_trap" else "wall", "tick": int(sim.tick), "x": at.x, "y": at.y,
			"x2": at.x + n - 1, "y2": at.y}
		if kind != "spike_trap":
			cmd["kind"] = kind
		sim._apply(cmd)
		var got: bool = (sim.defences != null and sim.defences.has_trap(at.x, at.y)) if kind == "spike_trap" else c.walls.kind_at(at.x, at.y) >= 0
		if not got:
			missed.append(kind)
	return missed

## A free row of n walkable tiles (with a free tile all round) east of the crate, scanning out from ring 12.
static func _open_run(sim, n: int) -> Vector2i:
	var c = sim.colony
	var w = sim.world
	for r in range(12, Defs.COLONY_RADIUS - n - 2):
		for oy in range(-r, r + 1):
			var x0 := posmod(c.home.x + r, Defs.WORLD_W)
			var y: int = c.home.y + oy
			var ok := true
			for ry in range(-1, 2):
				for rx in range(-1, n + 1):
					var tx := posmod(x0 + rx, Defs.WORLD_W)
					if w.blocked.has(Defs.tkey(tx, y + ry)) or not w.passable(tx, y + ry) \
							or c.walls.kind_at(tx, y + ry) >= 0:
						ok = false
						break
				if not ok:
					break
			if ok:
				return Vector2i(x0, y)
	return Vector2i(-1, -1)
