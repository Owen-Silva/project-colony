extends RefCounted
## Lane sandbox (Owen 12-05: "a test world or something where I have unlimited resources and everything is unlocked
## already, so I can view the economy tabs and stuff"). Static helpers; the state is two colony flags.
##
## Rules while `colony.sandbox` is on (saved as the optional colony key "sandbox"; absent = a survival world):
##  - Unlimited stock: Sim.step tops every resource up to STOCK once a sim second and Colony.capacity() is
##    Colony.SANDBOX_CAPACITY, so nothing runs out and storage never fills. Costs are still charged and shown; the
##    HUD shows the real (very large) numbers. Only at home (Colony.endless()): a base on
##    another planet has what ships bring. The hero's pack is unchanged: nothing is ever spent from it.
##  - Every tech node researched (on enable). Menu bar: ui/menu_registry.gd unlocks every slot.
##  - Instant build (`colony.instant_build`, default on): a placed site finishes at once (Sim "place").
##  - People live as usual: they eat, sleep, work, have children; hazards run as in any stage 3 colony.
## Survival worlds pay two flag checks a tick (Sim.step) and one in Colony.capacity().
##
## Developed town (`build_town`, once at world creation, deterministic for a seed): storage, houses, farms, the
## stage 2 chains (logs -> planks, wheat -> flour -> bread, stone -> cut stone), a research hut and TOWN_COLONISTS
## colonists, all finished and staffed, then the stage 4 economy is chartered through the facade's real charter
## (Econ.charter with Colony.econ_charter_input()) and run for ECON_WARMUP_HOURS econ hours so the Economy tabs
## have live data at once.
##
## Citizens worlds (lane cit-sbx; Sim.citizens_new_worlds on at world creation): the same plan is built as
## households (plan self-running-citizens 2.1 and 6 "Sandbox"): TOWN_FAMILIES are landed as families, each gets a home
## and the private workplaces (farms, workshops, gatherers) are owned by the families with the most free hands; depots,
## the campfire, the well, the research hut and the Town Hall stay public. The sandbox stock is the public stockpile
## (top_up credits the ledger), each family starts with a few days of food and its workshops' inputs moved out of it
## (ledger transfers, so stock == public + claims from tick 0). The charter is NOT signed: the town starts
## pre-charter, families run it and the player is the government (laws, crew, public works). The Empty start lands
## the way a citizens Survival world does (lane sbx-cit): the landing party as households on the first step
## (host_colony._land, its supplies public), with no Landing laws card (main skips it in a sandbox).

const Defs = preload("res://sim/defs.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Charter = preload("res://sim/charter.gd")   # lane charter: the Town Hall gate
const DC = preload("res://sim/citizens/defs_cit.gd")   # lane cit-sbx: the citizens Developed town
const Families = preload("res://sim/families.gd")

const STOCK := 9999                  # every resource is held at least this high in a sandbox world
## v0.2.1 (lane v021-check): the armoury's landmines are held at least this high too. A landmine is laid from the
## armoury (1 LANDMINE item, no resource cost), so a sandbox world with an empty armoury showed the Landmine tile
## blocked ("Order landmines in the Arms tab first") although every tech is researched and nothing runs out.
const MINES := 99
const ArmsScr = preload("res://sim/army/arms.gd")
const START_EMPTY := "empty"
const START_TOWN := "town"
const TOWN_COLONISTS := 36
const ECON_WARMUP_HOURS := 24        # one econ day before the player arrives (charts and news have points)

## [kind, where] in build order; where: "home" (round the crate) or a terrain group to sit next to.
const TOWN_PLAN := [
	["storage", "home"], ["storage", "home"], ["warehouse", "home"], ["campfire", "home"],
	["house", "home"], ["house", "home"], ["house", "home"], ["house", "home"],
	["stone_house", "home"], ["stone_house", "home"], ["house", "home"], ["house", "home"],
	["farm", "home"], ["farm", "home"], ["farm", "home"], ["farm", "home"],
	["mill", "home"], ["bakery", "home"],
	["woodcutter", "forest"], ["woodcutter", "forest"], ["sawmill", "home"],
	["quarry", "rock"], ["mason", "home"], ["forager", "bush"],
	["weaver", "home"], ["research_hut", "home"], ["well", "home"],
	["town_hall", "home"],     # lane charter: the chartered town has the hall its charter was signed in (last: the plan above is unchanged)
]

## Lane cit-sbx: the Developed town's families [adults, children, elders] in TOWN_PLAN home order (house x4, then the
## two stone houses for the two biggest families, then house x2). 28 adults, 6 children, 2 elders = TOWN_COLONISTS.
const TOWN_FAMILIES := [[3, 1, 0], [4, 1, 0], [3, 1, 1], [4, 0, 0], [4, 1, 1], [4, 1, 0], [3, 1, 0], [3, 0, 0]]
const TOWN_FOOD_DAYS := 3            # each family starts with this many days of meals (5 a day per person) of its own
const TOWN_INPUT_DAYS := 2           # and this many days of each owned workshop's input at full staff
const TOWN_BUILD_GOODS := [[Defs.Res.LOGS, 30], [Defs.Res.STONE, 15], [Defs.Res.PLANKS, 10]]   # for its own projects
const GIFT_DEFAULT := 100            # /gift <res> without a count
const GIFT_MAX := 99999
const NO_CHARTER := "Citizens town: no charter yet (sign it at the Town Hall; the families' workplaces become firms)."

## Sandbox rules on or off for a running world. On: every tech node researched and the stock topped up.
## Off: back to survival rules (what is in storage stays; nothing is re-locked).
static func enable(sim, on: bool) -> void:
	var c = sim.colony
	c.sandbox = on
	if on:
		c.tech.unlock_all(true)   # v0.2.1: the sandbox opens the modern tree too
		top_up(sim)

## Once a sim second in a sandbox world: every resource back up to STOCK.
static func top_up(sim) -> void:
	if not sim.colony.endless():
		return
	var st: Array = sim.colony.stock
	var cit = sim.colony.cit            # lane cit-sbx: citizens worlds credit the top-up to the public (ledger)
	for r in st.size():
		if int(st[r]) < STOCK:
			if cit != null:
				cit.deposit(0, r, STOCK - int(st[r]))
			st[r] = STOCK
	var ar = sim.colony.get("arms")
	if ar != null:
		var have: int = int(ar.total(ArmsScr.Arms.LANDMINE))
		if have < MINES:
			ar.add(ArmsScr.Arms.LANDMINE, 0, MINES - have)

## A new sandbox world, right after Sim.new_game (world creation, before tick 0). start: START_EMPTY / START_TOWN.
static func setup_new(sim, start: String, instant: bool = true) -> void:
	enable(sim, true)
	sim.colony.instant_build = instant
	if start == START_TOWN:
		build_town(sim)

## Build the developed town round the landing crate. Returns {"placed": n, "missed": [kinds], "charter": reason}.
static func build_town(sim) -> Dictionary:
	if sim.colony.cit_host != null:
		return _build_citizens_town(sim)   # lane cit-sbx
	var c = sim.colony
	var missed: Array = []
	var placed := 0
	for step in TOWN_PLAN:
		var kind: String = step[0]
		var near: Vector2i = c.home if step[1] == "home" else _nearest(sim, String(step[1]), c.home)
		var p := _spot(sim, kind, near)
		if p.x < 0 and near != c.home:
			p = _spot(sim, kind, c.home)
		if p.x < 0:
			missed.append(kind)
			continue
		var id: int = c.place_checked(kind, p.x, p.y)
		if id == 0:
			missed.append(kind)
			continue
		c.debug_complete(id)
		placed += 1
	c.add_colonists(maxi(0, TOWN_COLONISTS - c.agents.size()))
	for b in c.buildings:
		var cap := int(Defs.bdef(b.kind).get("cap", 0))
		if b.done and cap > 0:
			c.set_workers(int(b.id), cap)
	top_up(sim)
	var why := charter(sim, ECON_WARMUP_HOURS)
	return {"placed": placed, "missed": missed, "charter": why}

## Lane cit-sbx: the Developed town as households (citizens worlds). Same plan and spot search as build_town; the
## families land first so every private building is placed with its owner and finished through the facade
## (on_building_done gives each family its home). Returns build_town's dict plus "households" and "crew".
static func _build_citizens_town(sim) -> Dictionary:
	var c = sim.colony
	var cit = c.cit
	# 1. The families: TOWN_COLONISTS people round the crate, grouped as TOWN_FAMILIES (ages as the landing party's).
	var first: int = c.agents.size()
	var people := 0
	for f in TOWN_FAMILIES:
		people += int(f[0]) + int(f[1]) + int(f[2])
	c.add_colonists(people)
	var groups: Array = []
	var i := first
	for f in TOWN_FAMILIES:
		var g: Array = []
		for ls in 3:
			for _k in int(f[ls]):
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
	var hids: Array = []           # family index -> hid
	var free: Array = []           # family index -> adults without a workplace yet
	for g in groups:
		hids.append(int(cit.household_of(int(g[0]))))
		var n := 0
		for aid in g:
			if Families.can_work(c.agent(int(aid))):
				n += 1
		free.append(n)
	# 2. The plan, placed in build_town's order; private kinds are owned (homes in family order, workplaces to the
	#    family with the most free adults, ties to the lower index) and finished with their owner set.
	var missed: Array = []
	var placed := 0
	var home_i := 0
	var owner_of := {}             # bid -> family index (private workplaces)
	for step in TOWN_PLAN:
		var kind: String = step[0]
		var near: Vector2i = c.home if step[1] == "home" else _nearest(sim, String(step[1]), c.home)
		var p := _spot(sim, kind, near)
		if p.x < 0 and near != c.home:
			p = _spot(sim, kind, c.home)
		if p.x < 0:
			missed.append(kind)
			continue
		var id: int = c.place_checked(kind, p.x, p.y)
		if id == 0:
			missed.append(kind)
			continue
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
		placed += 1
	c.cit._rebuild_index()   # owners were written after the instant build had indexed each building as public (a load rebuilds it)
	# 3. Jobs: each family staffs its own workplaces (adults in ascending id); the adults left over form the works
	#    crew, which staffs the public buildings (set_workers only hands public jobs to the crew).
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
			c.set_workers(int(b.id), cap)     # private buildings are refused here (their families staffed them)
	# 4. Goods: the sandbox stock is the public stockpile; each family gets its own share out of it (ledger moves,
	#    stock unchanged): meals for TOWN_FOOD_DAYS, its workshops' inputs for TOWN_INPUT_DAYS, a few building goods.
	top_up(sim)
	var meals_day: int = Defs.DAY_TICKS / Defs.EAT_INTERVAL
	for fi in groups.size():
		var hid: int = int(hids[fi])
		cit.transfer(0, hid, Defs.Res.FOOD, meals_day * TOWN_FOOD_DAYS * (groups[fi] as Array).size())
		for gr in TOWN_BUILD_GOODS:
			cit.transfer(0, hid, int(gr[0]), int(gr[1]))
	for b in c.buildings:
		if not owner_of.has(int(b.id)):
			continue
		var u: Array = DC.UNITS_DAY.get(String(b.kind), [])
		if u.size() == 4 and int(u[2]) >= 0:
			var hid: int = int(hids[int(owner_of[int(b.id)])])
			cit.transfer(0, hid, int(u[2]), int(u[3]) * int(Defs.bdef(b.kind).get("cap", 0)) * TOWN_INPUT_DAYS)
	cit.log_line("Developed town: %d families, %d people, %d private buildings" % [groups.size(), people,
		owner_of.size() + home_i])
	return {"placed": placed, "missed": missed, "charter": NO_CHARTER, "households": groups.size(), "crew": crew.size()}

## Charter the stage 4 economy now (the facade's own charter path), then run `warmup` econ hours. "" or a reason.
static func charter(sim, warmup: int = 0) -> String:
	var c = sim.colony
	if c.econ != null and c.econ.chartered():
		return "The town already has a charter."
	var e = Econ.new()
	var why: String = e.charter(c.econ_charter_input(), int(sim.tick))
	if why != "":
		return why
	c.econ = e
	if c.cit_host != null:
		c.cit_host.cit.handover()   # lane charter-handover: the families' goods go public, the market day stops
	for i in warmup:
		e.hour(sim)
	return ""

## An econ_* command (Sim._apply). Before the charter only econ_charter does anything.
static func econ_command(sim, cmd: Dictionary) -> String:
	var c = sim.colony
	if String(cmd.get("type", "")) == "econ_charter":
		var no: String = Charter.refusal(c)     # lane charter: signed at a finished Town Hall (sandbox worlds skip it)
		if no != "":
			return no
		var why := charter(sim)
		if why == "":
			sim.event("The town charter is signed. The town's money is the %s (%s)." % [Charter.currency_name(c),
				Charter.currency_symbol(c)])
		return why
	if c.econ == null:
		return "The town has no charter yet."
	# v023-simfix: online, the lockstep stamps every player command with "by" = the sender's pid (net/lockstep.gd
	# _run_bundle), but to econ "by" means "the official with this ROLE made it" (econ.apply_official sets it). A
	# player's command is always the player's: hand econ a copy without "by" (Sim._apply already ran the player as
	# the acting one). Single player never stamps "by", so the same dict goes through untouched. Officials call
	# econ.apply_official directly and keep their role "by".
	if cmd.has("by"):
		cmd = cmd.duplicate()
		cmd.erase("by")
	return c.econ.apply_command(cmd, sim)

## Console cheats (Sim._cheat): sandbox [on|off], instant [on|off], unlockall (every tech + the charter), charter.
static func cheat(sim, name: String, args: Array) -> void:
	var c = sim.colony
	var a0 := String(args[0]).to_lower() if args.size() > 0 and args[0] != null else ""
	match name:
		"sandbox":
			var on: bool = (not c.sandbox) if a0 == "" else (a0 == "on")
			if a0 != "" and a0 != "on" and a0 != "off":
				sim.event("Usage: /sandbox on|off")
				return
			enable(sim, on)
			sim.event("Sandbox on: unlimited stock, every tech researched, every menu open, instant build %s." %
				("on" if c.instant_build else "off") if on else "Sandbox off: survival rules again.")
		"instant":
			if not c.sandbox:
				sim.event("Instant build is a sandbox rule: /sandbox on first.")
				return
			if a0 != "" and a0 != "on" and a0 != "off":
				sim.event("Usage: /instant on|off")
				return
			c.instant_build = not c.instant_build if a0 == "" else a0 == "on"
			sim.event("Instant build %s." % ("on" if c.instant_build else "off"))
		"unlockall", "unlock_all":
			c.tech.unlock_all(true)
			var why := charter(sim) if c.econ == null or not c.econ.chartered() else ""
			sim.event("Unlocked every tech%s." % (" and chartered the town economy" if why == "" and c.econ != null else ""))
			if why != "" and why != "The town already has a charter.":
				sim.event("No charter: " + why)
		"charter":
			var why := charter(sim)
			sim.event("The town economy is chartered." if why == "" else why)
		"gift":
			gift(sim, args)
		"law":
			law(sim, args)

## Lane cit-sbx, sbx-cit: /gift <resource> [n] (Sim._cheat, through the command queue): n goods into storage, owned
## by the families (their private stocks in the citizens ledger), split evenly across the live households; the
## remainder goes one each to the lowest household ids. /give stays the public stockpile. Sandbox citizens worlds only.
static func gift(sim, args: Array) -> void:
	var c = sim.colony
	var usage := "Usage: /gift <resource> [1-%d]  (%s)" % [GIFT_MAX, ", ".join(Defs.RES_IDS)]
	if not c.sandbox:
		sim.event("/gift is a sandbox command (it fills the families' own stocks): /sandbox on first.")
		return
	if c.cit == null:
		sim.event("/gift is for citizens worlds (it fills the families' own stocks); /give fills the public stockpile.")
		return
	var r := Defs.res_index(String(args[0])) if args.size() > 0 and args[0] != null else -1
	var n := GIFT_DEFAULT
	if args.size() > 1 and args[1] != null:
		var s := str(args[1])
		n = s.to_int() if s.is_valid_int() else -1
	if r < 0 or n < 1 or n > GIFT_MAX or args.size() > 2:
		sim.event(usage)
		return
	var hids: PackedInt32Array = c.cit.household_ids()
	if hids.is_empty():
		sim.event("/gift: no families yet (they land on the first step).")
		return
	var got: int = c.deposit_goods(r, n)       # into storage, public in the ledger ...
	var each: int = got / hids.size()
	var extra: int = got % hids.size()
	for i in hids.size():
		var share: int = each + (1 if i < extra else 0)
		if share > 0:
			c.cit.transfer(0, int(hids[i]), r, share)   # ... then owned by the families (stock unchanged)
	sim.event("Gave %d families %d %s (%d each%s)%s." % [hids.size(), got, Defs.RES_NAMES[r], each,
		" +1 for %d" % extra if extra > 0 else "", "" if got == n else " (storage full)"])

## Lane cit-sbx: /law <name> <value> (Sim._cheat): sets a government law through the citizens' own cit_law command
## (gov.gd validates and refuses; saved and hashed with the citizens state). Citizens worlds only. Levy is given in
## percent (0-50) and sent as basis points; shelter_grant takes on/off or 1/0.
static func law(sim, args: Array) -> void:
	var c = sim.colony
	var names := ", ".join(DC.LAW_NAMES)
	if c.cit == null:
		sim.event("Laws are for citizens worlds (families run the town): /citizens on, then make a new world.")
		return
	var name := String(args[0]).to_lower() if args.size() > 0 and args[0] != null else ""
	if not DC.LAW_NAMES.has(name):
		sim.event(("Unknown law '%s'. Laws: %s" % [name, names]) if name != "" else "Usage: /law <name> <value>  (%s)" % names)
		return
	if args.size() != 2 or args[1] == null:
		sim.event("Usage: /law %s <value>  (now %s)" % [name, str(c.cit.law(name))])
		return
	var v: Variant = str(args[1]).to_lower()
	match name:
		"levy":
			var pct: String = str(v).trim_suffix("%")
			v = pct.to_int() * 100 if pct.is_valid_int() else -1
		"shelter_grant":
			v = 1 if v == "on" or v == "1" else (0 if v == "off" or v == "0" else -1)
	var why: String = c.cit.apply_command({"type": "cit_law", "tick": int(sim.tick), "name": name, "value": v})
	if why != "":
		sim.event(why + ".")
		return
	var now = c.cit.law(name)
	sim.event("Law: %s is now %s." % [name, ("%d %%" % (int(now) / 100)) if name == "levy" else str(now)])

# --- Layout helpers (the bench's spot search: a valid spot with a free walkway ring) ------------------------------

const GROUPS := {"forest": [Defs.Terrain.FOREST], "rock": [Defs.Terrain.ROCK, Defs.Terrain.BOULDER], "bush": [Defs.Terrain.BUSH]}

## The nearest tile of a terrain group within 24 tiles of `from` (ring order), else `from`.
static func _nearest(sim, group: String, from: Vector2i) -> Vector2i:
	var types: Array = GROUPS.get(group, [])
	for r in 24:
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) == r and types.has(sim.world.tile(from.x + ox, from.y + oy)):
					return Vector2i(posmod(from.x + ox, Defs.WORLD_W), from.y + oy)
	return from

## A spot where `kind` may be placed near `near` with a free walkway ring round the footprint, else (-1, -1).
static func _spot(sim, kind: String, near: Vector2i) -> Vector2i:
	var sz: Vector2i = Defs.bdef(kind).size
	for r in range(2, 30):
		for oy in range(-r, r + 1):
			for ox in range(-r, r + 1):
				if maxi(absi(ox), absi(oy)) != r:
					continue
				var x := posmod(near.x + ox, Defs.WORLD_W)
				var y := near.y + oy
				var ok := true
				for ry in range(-1, sz.y + 1):
					for rx in range(-1, sz.x + 1):
						if sim.world.blocked.has(Defs.tkey(x + rx, y + ry)) or not sim.world.passable(x + rx, y + ry):
							ok = false
							break
					if not ok:
						break
				if ok and sim.placement_error(kind, x, y) == "":
					return Vector2i(x, y)
	return Vector2i(-1, -1)
