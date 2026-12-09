extends RefCounted
## Lane sandbox (Owen 12-05: "a test world or something where I have unlimited resources and everything is unlocked
## already, so I can view the economy tabs and stuff"). Static helpers; the state is two colony flags.
##
## Rules while `colony.sandbox` is on (saved as the optional colony key "sandbox"; absent = a survival world):
##  - Unlimited stock: Sim.step tops every resource up to STOCK once a sim second and Colony.capacity() is
##    Colony.SANDBOX_CAPACITY, so nothing runs out and storage never fills. Costs are still charged and shown; the
##    HUD shows the real (very large) numbers. The hero's pack is unchanged: nothing is ever spent from it.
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

const Defs = preload("res://sim/defs.gd")
const Econ = preload("res://sim/econ/econ.gd")
const Charter = preload("res://sim/charter.gd")   # lane charter: the Town Hall gate

const STOCK := 9999                  # every resource is held at least this high in a sandbox world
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

## Sandbox rules on or off for a running world. On: every tech node researched and the stock topped up.
## Off: back to survival rules (what is in storage stays; nothing is re-locked).
static func enable(sim, on: bool) -> void:
	var c = sim.colony
	c.sandbox = on
	if on:
		c.tech.unlock_all()
		top_up(sim)

## Once a sim second in a sandbox world: every resource back up to STOCK.
static func top_up(sim) -> void:
	var st: Array = sim.colony.stock
	for r in st.size():
		if int(st[r]) < STOCK:
			st[r] = STOCK

## A new sandbox world, right after Sim.new_game (world creation, before tick 0). start: START_EMPTY / START_TOWN.
static func setup_new(sim, start: String, instant: bool = true) -> void:
	enable(sim, true)
	sim.colony.instant_build = instant
	if start == START_TOWN:
		build_town(sim)

## Build the developed town round the landing crate. Returns {"placed": n, "missed": [kinds], "charter": reason}.
static func build_town(sim) -> Dictionary:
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
			c.tech.unlock_all()
			var why := charter(sim) if c.econ == null or not c.econ.chartered() else ""
			sim.event("Unlocked every tech%s." % (" and chartered the town economy" if why == "" and c.econ != null else ""))
			if why != "" and why != "The town already has a charter.":
				sim.event("No charter: " + why)
		"charter":
			var why := charter(sim)
			sim.event("The town economy is chartered." if why == "" else why)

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
