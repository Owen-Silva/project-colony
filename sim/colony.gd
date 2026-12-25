extends RefCounted
## The colony: stockpile, buildings and colonists. Pure sim state + rules (no nodes, Input or
## wall-clock); the Sim owns one and calls tick() once per sim tick.
##
## Population is anonymous: the player sees counts and assigns NUMBERS of workers. Inside the sim
## each colonist is still a lightweight agent (position, assignment, carried goods, task) so they
## can be watched walking, working and hauling. Everything an agent knows is plain data in
## `agents` (Dictionaries, id order); a later stage can swap far/large populations for counts.
##
## The stockpile is colony-wide (`stock`); storage buildings (the crate, storage) are where goods
## are dropped off / picked up, and their capacity caps what haulers bring in.
##
## Determinism: agents and buildings are processed in id order, randomness only from the sim's
## RNG, at most PATHS_PER_TICK path searches per tick (the rest wait a tick).

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const WayAhead = preload("res://sim/way_ahead.gd")   # way-cheap: a look's ways, worked out while it waits
const CrewSail = preload("res://sim/crew_sail.gd")   # v0.2.3 crew boats (lane v023-crewsail)
const T = Defs.Terrain
const R = Defs.Res
const Tech = preload("res://sim/tech.gd")
const Power = preload("res://sim/power.gd")
const Industry = preload("res://sim/industry.gd")
const Automation = preload("res://sim/automation.gd")
const Hazards = preload("res://sim/hazards.gd")
const Families = preload("res://sim/families.gd")   # lane families: ages, children, old age, migrants
const Hauling = preload("res://sim/hauling.gd")   # lane hauling: big things lie on the ground until carried
const Econ = preload("res://sim/econ/econ.gd")    # stage 4 economy facade (ECON_CONTRACT section 3)
const DefsCit = preload("res://sim/citizens/defs_cit.gd")   # citizens phase 1 (lane cit1)
const Charter = preload("res://sim/charter.gd")   # lane charter2: a chartered Town Hall can't be removed
const Bridges = preload("res://sim/bridges.gd")   # v0.2.2 bridges (lane v022-bridges)
const TransportCore = preload("res://sim/transport/transport.gd")   # v0.2.3 transport: placement helper (touches_deck)
const WeatherDefs = preload("res://sim/weather_defs.gd")   # lane sun-l3: wx_hold
const Outp = preload("res://sim/outposts.gd")   # v0.2.3 outposts (lane out-core): claims, placement and removal hooks
const PlanetRules = preload("res://sim/space/planet_rules.gd")   # lane planet-rules
const RaidWords = preload("res://sim/army/raid_words.gd")   # stone-dry: the compass word for the rock farther out
const Levels = preload("res://sim/levels.gd")   # v0.2.4 building levels (lane LV-B): upgrades (sites, "up" tasks)
const Look = preload("res://sim/look.gd")   # lane look-pure: a step and a panel keep separate per-tick answers
const LevelsGrowth = preload("res://sim/levels_growth.gd")   # LV-C: econ_desirability
const ShutIn = preload("res://sim/shut_in.gd")   # lane closed-off: a pure read, for the words of an event only

const PATHS_PER_TICK := 4
## Lane dawn (QA run 2 S2-1): idle colonists who may look for work (`_think_idle`) per tick. At dawn every jobless
## colonist used to search in the same tick (3.5-4 ms each, 100+ ms ticks at pop 47); the rest now look on the next
## ticks, in agent order. Equal to PATHS_PER_TICK: every idle job starts with a path, so the ones past the budget
## would have stood waiting for a path anyway. A count per tick (never time): the same game on every machine.
const IDLE_THINKS_PER_TICK := 4
const SANDBOX_CAPACITY := 1000000   # lane sandbox: storage room in a sandbox world
const ECON_SCALE := 5              # citizens per colonist in the economy (ECON_CONTRACT 3.1 "colonists x SCALE")
const MAX_BUILDERS := 3
const BUILD_SHIFT := 60          # builders re-think every 2 s so new priorities get picked up
const WANDER_WAIT := 75
const PF_HOME := 3               # v0.2.1 Bug 14: failed path searches in a row before an idle colonist walks home
const PF_WAIT := 150             # ... and each failed walk past that waits this much longer (to PF_WAIT_MAX)
const PF_WAIT_MAX := 600
const OUT_MAX := 6               # lane closed-in: a colonist shut in climbs over at most this many building tiles to get out
const OUT_AGAIN := 16            # ... and a pocket of more than one tile is looked at again every 16th failed search
const OUT_POCKET := 8            # ... an idle one asks once a game hour if he stands in a closed pocket of at most this many tiles
const OUT_ASK := Defs.DAY_TICKS / 24
const OUT_TRIES := 3             # ... and at most this many pieces of open ground are tried as the way out
const D4 := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const WANDER_R := 6              # the reach square round the crate the wander pick reads (picks are home +- 4)
const SKIP_TICKS := 1800         # an unreachable resource tile is ignored for a minute
const FARM_FIELDS := 12
const TILLABLE := [T.GRASS, T.DIRT, T.SAND, T.GRAVEL]
const GATHER_WORDS := {"woodcutter": "trees", "quarry": "rock", "forager": "berry bushes"}
const REGROWS_INTO := {T.STUMP: T.FOREST, T.BUSH_PICKED: T.BUSH}   # counts as a future resource

var world
var rng: RandomNumberGenerator   # the sim's RNG (shared, never re-seeded here)
var difficulty: int = Defs.Difficulty.CHILL:
	set(v):
		difficulty = v
		wx_quiet = -2   # lane sun-l3
var tick := 0                    # mirrored from the sim at the start of each tick

var stock := Defs.zeros()        # colony stockpile by Defs.Res
var stock_reserved := Defs.zeros()   # promised to haulers who are on their way to pick it up
var storage_incoming := 0        # units on their way INTO storage (capacity reservation)
var buildings: Array = []        # Dictionaries, id order (see _new_building)
var agents: Array = []           # Dictionaries, id order (see _new_agent)
## MP-CORE: building and colonist ids come from the world's one counter (world-unique ids); one colony draws
## exactly today's ids. Read only where an id is made or saved (never in a hot loop).
var next_id: int:
	get:
		return world.next_id
	set(v):
		world.next_id = v
var home := Vector2i.ZERO:       # the landing crate tile: colony centre
	set(v):
		home = v
		wx_quiet = -2   # lane sun-l3
var regrow := {}                 # tile key -> [ready tick, from terrain, to terrain]
var reserved := {}               # tile key -> agent id (resource/field tiles being worked)
var eat_timer := 0
var relief := 0                   # v0.3.1 away: nobody is left; the tick a new landing party is due (0 = someone lives here). Saved and hashed only while > 0
var hunger := 0                  # missed meals, colony-wide
var produced := Defs.zeros()     # lifetime production (stats, tests)
var growth := 0                  # stage 2: seconds banked toward the next settler
var meal_credit := 0             # stage 2: meals left from the last bread/meat eaten

# Hazard state the sim sets at the start of each colony step (derived; not saved).
var night_call := false          # colonists head for (and stay in) shelter
var cold_now := false            # night: colonists outside shelter and campfire warmth get cold
var storm_now := false
var move_pct := 100              # storm slow-down
# Lane sun-l3 (sim/weather.gd, sim.weather_on): the home's weather, set by the sim each tick (derived; not saved).
var wx_on := false               # live weather is on (off: the fields below stay neutral)
var wx_cell := 0                 # env byte at home: kind | level << 3 | wind dir << 5
var wx_season := 0               # 0 spring .. 3 winter at home
var grace_pct := 100             # cold grace percent (Hard: winter or snow)
var crop_pct := 100              # crop growth percent (drought; Hard: the seasons)
var wx_call_gen := -1            # Weather._call_tick cache (derived; not saved): the table stamp, home key and
var wx_call_home := -1           # the first tick of the Hard shelter call for a storm due at home
var wx_call_t := 0
var wx_ap_gen := -1              # Weather.apply_colony cache (derived; not saved): the table stamp, home key, day /
var wx_ap_home := -1             # difficulty / wet / drought key, and the packed result (move % | storm << 8 |
var wx_ap_key := -1              # snow cold << 9 | shelter call on << 10)
var wx_ap_out := 0
var wx_quiet := -2               # derived: the table stamp (sim.wx_gen) under which the sim need not even ask: storm_now and
                                 # move_pct stand as they are, night_call and cold_now need no weather. -2 = ask
## Weather.apply_colony's answer again (into storm_now / move_pct / night_call / cold_now) while nothing it reads has
## changed: same table stamp, home, day, difficulty, wet ground and drought. False = not cached, work it out. Here, not
## in weather.gd, because a script reads its own members several times faster than another object's.
func wx_hold(gen: int, day: int, t: int) -> bool:
	if wx_ap_gen != gen or wx_ap_home != home.x * 16384 + home.y or wx_ap_key != day * 64 + difficulty * 4 \
			+ (2 if rain_s > 0 else 0) + (1 if drought_days >= WeatherDefs.DROUGHT_ONSET_DAYS else 0):
		return false
	var o := wx_ap_out
	if o >= 512:
		if o >= 1024 and not night_call:   # Hard: the shelter call
			if (o & 256) != 0:
				night_call = true
			elif wx_call_gen != gen or wx_call_home != wx_ap_home:
				return false
			else:
				night_call = t >= wx_call_t
		if (o & 512) != 0:
			cold_now = true
	storm_now = (o & 256) != 0
	move_pct = o & 255
	wx_quiet = gen if (o & 512) == 0 and (o < 1024 or ((o & 256) == 0 and wx_call_gen == gen and wx_call_home == wx_ap_home \
		and wx_call_t >= t + WeatherDefs.REFRESH)) else -2   # Hard: no storm here, no shelter call before the next stamp
	return true

var drought_days := 0            # hashed / saved by the sim ("wx"): planet days under a drought
var rain_s := 0                  # ... and seconds the ground stays wet after rain or snow
var events: Array = []           # the sim's event list (view-only messages)
var event_to: Array = []         # MP-CORE: recipient pid per `events` entry (-1 = everyone); shared with Sim.event_to
var pid := 0                     # MP-CORE: the owning player's pid (Sim sets it before land / from_dict)
var others: Array = []           # MP-CORE: the OTHER colonies of this world, pid order (Sim sets it; [] in single player)

var creatures                    # the sim's creatures (ranch workers lead grazers away); set by Sim
var orders = null                # lane orders: sim/orders.gd (the player's direct orders); set by Sim
var civs = null                  # lane civs: sim/civs/civs.gd (settlement land: no building, no gathering); set by Sim
## v0.2.3 transport (sim/transport/API.md 2): the Sim (runtime ref, not saved), set by Sim beside `civs`. Null = no
## port hooks at all (bare colonies in tests and benches). Every hook below also does nothing while Sim.transport is
## null (no port ever built), so a world without a dock runs and hashes exactly as before.
## v023-leak: held WEAK (the Sim holds this colony: a strong ref back made a Sim <-> Colony cycle, so every Sim, its
## World and their scripts outlived the game: "34 resources still in use at exit"). Reads and writes are unchanged.
var port_host:
	get:
		return _port_w.get_ref() if _port_w != null else null
	set(v):
		_port_w = weakref(v) if v != null else null
var _port_w: WeakRef = null
var families = null              # lane families: sim/families.gd (life stages, births, migrants); set by Families.setup
# Stage 3 (lane s3sim; NOTES "Stage 3 contract"): tech tree, power (derived), roads (tile key -> 1),
# mined deposits (deposit id -> units), auto-assign toggle, view-only effects (set to sim.fx by Sim).
var tech = Tech.new()
var power = Power.new()
const Pad = preload("res://sim/space/pad.gd")   # SPACE pad: the launch pad and the rocket on it
const Walls = preload("res://sim/army/walls.gd")   # army wave 1: this colony's wall pieces (walls.gd hooks)
const AD = preload("res://sim/army/army_defs.gd")   # army wave 1: factions (defences H10)
const DefencesScr = preload("res://sim/army/defences.gd")   # v0.2.1 L11: restock goods (ammo_item_of / rounds_per)
const ArmsItems = preload("res://sim/army/arms.gd")         # v0.2.1 L11: SHOT for restock_good
const WUPG_TICKS := 300          # v0.2.1 L11: colonist work (x100 at full productivity) to finish one wall upgrade
const ARM_ITEM_CARRY := Defs.CARRY_MAX * 10   # v0.2.1 L11: armoury rounds per trip (= CARRY_MAX crates' worth of rounds)
const WALL_BLOCK := -1                              # world.blocked value of a wall piece (building ids are > 0)
var walls = Walls.new()                             # army wave 1: saved only once it ever held a piece
const ColonyArmy = preload("res://sim/colony_army.gd")   # army wave 1 (barracks B5)
var mil = null                   # ColonyArmy (lane army-barracks); null = no soldiers ever / none left
var arms = null                  # Arms armoury (v0.2.1 L5; ColonyArmy.arms_init); saved / hashed only when non-empty
var arms_market = null           # ArmsMarket (v0.2.1 L5); saved / hashed only when non-empty
var arms_host = null             # ColonyArmy.ArmsHost: kept here because the market holds it by WeakRef
var couriers := 0                # letters: colonists away as couriers (sim/letters.gd holds them; derived, not saved)
var defences = null:             # army wave 1: the Sim's Defences (runtime ref, set by the Sim; never saved or hashed)
	set(v):
		defences = v
		_def_gate = _gate_of(v)
var supply = null:               # army wave 1 (supply H5): the Sim's Supply (runtime ref, set by the Sim; never saved or hashed)
	set(v):
		supply = v
		_sup_gate = _gate_of(v)
# Perf (lane army-perf-n1): the `gate` Arrays of defences / supply (shared by reference, see defences.gd / supply.gd).
# [0] == 0 = no piece / no army turret row ever: _think_idle skips its two method calls on one typed read each.
# null -> _GATE_OFF (the old checks were false); an object without a gate (a test stub) -> _GATE_ON (always check).
const _GATE_OFF := [0]
const _GATE_ON := [1]
var _def_gate: Array = _GATE_OFF
var _sup_gate: Array = _GATE_OFF
# v0.2.1 L11: tile keys of this colony's wall pieces with an upgrade ordered (ascending). Derived, never saved: rebuilt
# from walls (upgrade_pending_at) whenever dirty (a new colony / a load starts dirty; wall_upgrade(+cancel) and a
# finish set it). Entries are re-checked when used, so a stale list picks exactly what a fresh one would.
var _wupg := PackedInt32Array()
var _wupg_dirty := true

static func _gate_of(o) -> Array:
	if o == null:
		return _GATE_OFF
	var g = o.get("gate")
	return g if g is Array else _GATE_ON
var roads := {}
var _dk: Dictionary = {}   # v0.2.2: world.decks, cached typed (the sim hot paths read it every tick; world is untyped)
var mined := {}
var auto_assign := false
# v0.3.1: since when the town has asked the market in vain for bricks, concrete or glass: works kind -> [tick the asking
# began, units in store then, ASK_TOLD + ASK_LEFT]. Hashed and saved (key "works_ask") only when not empty.
var works_ask := {}
# stone-dry: what the town knows of its rock running out: "low" 1 = the early warning is behind it, "x"/"y" = a place where
# a quarry still fits at home, "none" 1 = there is no such place, "told" 1 = the way out was said; "look", "say" and "left"
# only while a look is under way (_tick_look). Hashed and saved
# (key "rock") only when not empty: a town with rock enough keeps none of it.
var rock := {}
# coal-way: the same for the goods in deposits, a note for each by its word ("coal"): "low", "told", "say", "left" and "look" as
# above; "dep", "op", "x", "y" = a place for a mine (its deposit, the outpost whose land it is in or 0, the tile); "ok" 1 = an
# outpost's mine still digs; "out", "ox", "oy" = coal seen farther out; "ex", "ey" = where the land nobody has seen begins;
# "dark" = there is some near home, only on land nobody has seen ("dim": so far, while the look is on);
# "ops" = the outposts at that look. Hashed and saved
# (key "ways") only when not empty.
var ways := {}
var fx: Array = []
var ground = Hauling.new()        # lane hauling: piles on the ground (saved by Sim as the optional "ground" key)
# Lane sandbox (sim/sandbox.gd): a sandbox world never runs out (Sim tops stock up, capacity is unlimited) and sites
# finish at once while instant_build is on. Saved as the optional key "sandbox" (absent = a survival world).
# v0.2.4 LV-B: the setter mirrors it into tech.sandbox (every research stage open in a sandbox world).
var sandbox := false:
	set(v):
		sandbox = v
		if tech != null:
			tech.sandbox = v
var instant_build := true
# Stage 4 economy facade (ECON_CONTRACT 10): null until the town is chartered (survival play pays one null check a
# tick); saved as the optional key "econ" only once chartered, so unchartered saves and hashes are unchanged.
# MP-CORE (decision C): assigning binds the economy to this colony (Econ.bind, a weak reference), so its host() is
# this colony even when a view asks about another player's economy. Setter only: reads stay plain field reads.
var econ = null:
	set(v):
		econ = v
		if v != null and v.has_method("bind"):
			v.bind(self)
		if tech != null:   # v0.2.4 LV-B: a signed charter opens research stage 4 (tech.chartered; from_dict refreshes it)
			tech.chartered = v != null and v.has_method("chartered") and v.chartered()
# Citizens phase 1 (lane cit1, CITIZENS_CONTRACT 7): the facade (sim/citizens/citizens.gd) and its host
# (sim/citizens/host_colony.gd), both null unless citizens are on; every hook below is one null test when off.
var cit = null
var cit_host = null
# Lane planet-rules (derived from the world's params in _init; never saved or hashed; plain at home):
var pl_work := 100               # outdoor work in per cent (air)
var pl_even := Defs.COLONIST_SPEED        # a straight step in SUB a tick on even tiles (gravity)
var pl_odd := Defs.COLONIST_SPEED         # the same on odd tiles
var pl_diag := Defs.COLONIST_SPEED_DIAG
var cit_wpct := 100              # citizens (lane gov-laws): the work-day law in per cent, set by the host (derived)
var cit_fires := false           # citizens (lane gov-laws): night work "fires", set by the host (derived)
var cit_jobs := false            # citizens v0.2.1 jobs (lane v021-J2): cit.jobs_on, set by the host (derived; arms.gd reads it)
var _paths_left := 0
var crew_trips := 0             # v0.2.3 crew boats: crossings started (not saved; tests and QA read it)
var _out_left := 1               # lane closed-in, derived: looks for a way out left this tick (_climb_out)
var _idle_left := -1             # derived: idle searches left this tick (-1 = no limit: outside step(), tests/tools)
var _cap_hold := -1              # derived: capacity() held for one idle search (-1 = none; see _think)
## Lane perf-city2, late-fast (derived, never saved): capacity() kept across calls and steps, with the building list's
## version (_bld_key), Big storage known or not and the party's crate (-1 = no citizens) it was worked out with: a change
## of any of them makes a new one. [STEP, LOOK] slots as in sim/look.gd.
var _cap2 := PackedInt64Array([0, 0])
var _cap_key2 := PackedInt64Array([-1, -1])
var _cap_big2 := PackedInt64Array([0, 0])
var _cap_crate2 := PackedInt64Array([0, 0])
var _cap_live := false           # inside step()'s agent loop (_ss_memo)
var _ss_memo := -1               # lane v021-nostore (derived, never saved): 1/0 = an unfinished store site exists; _bld_changed clears it
## Lane late-fast (derived, never saved or hashed): the building list's version. _bld_changed() raises it after EVERY
## change of the list or of a building's done / kind / level / place (add, complete, remove, load, level up, a grown or
## shrunk lot, the economy's instant building, a bridge upgrade). An answer that reads only those is kept until
## _bld_key() moves, in two slots as in sim/look.gd. A new writer of b.done, b.kind, b.lv, b.x or b.y calls it too.
var _bver := 0
var _fires_key2 := PackedInt64Array([-1, -1])   # campfire_tiles(): the _bld_key() each answer was made for
var _fires2 := [[], []]
var _quar_key := -1             # _quarries(): the _bld_key() the list was made for
var _quar: Array = []
var _ib_key2 := PackedInt64Array([-1, -1])
var _ib2: Array = [[], []]
static var cache_verify := false # tests only: every kept answer is also worked out afresh and compared
static var cache_stats := PackedInt64Array([0, 0, 0])   # with cache_verify: kept answers used, made afresh, wrong
static var cache_wrong: Array = []   # what was wrong (the first few)
var _by_id := {}                 # derived: id -> building
var ocl := PackedInt32Array()    # v0.2.3 outposts (derived, never saved or hashed): claim cache, owned by sim/outposts.gd
var ocl_ok := false              # v0.2.3 outposts: false = sim/outposts.gd rebuilds ocl on the next query
var _op_n := -1                  # v0.2.3 outposts (lane out-colony; derived, never saved or hashed): outpost rows (-1 = recount)
var _opc := {}                   # v0.2.3 outposts (lane out-colony; derived): building id -> bid of the claim's outpost (0 = home)
## derived per tick: housing id -> colonists with a bed there
var _beds2 := [{}, {}]
var _beds: Dictionary:
	get: return _beds2[Look.on]
	set(v): _beds2[Look.on] = v
var _beds_tick2 := PackedInt64Array([-1, -1])
var _beds_tick: int:
	get: return _beds_tick2[Look.on]
	set(v): Look.put(_beds_tick2, v)
var _upg: Array = []              # v0.2.4 LV-B (derived from the saved "up" keys): ids of upgrading buildings, sorted
## fs-perf-2 (derived): bumped on every _beds recount and when a bed comes free (drop_bed); between bumps counts only go up
var _beds_gen2 := [0, 0]
var _beds_gen: int:
	get: return _beds_gen2[Look.on]
	set(v): _beds_gen2[Look.on] = v
var _bld_epoch := 0              # fs-perf-2 (derived): bumped when a building is added, finished or removed
## fs-perf-2 (derived, never saved or hashed): _refuge_bed's list of finished housing with beds, building order
class RefugeList:
	var b: Array = []
	var beds := PackedInt32Array()   # ... its beds
	var cx := PackedInt32Array()     # ... its center tile
	var cy := PackedInt32Array()
	var id := PackedInt64Array()     # ... int(id) (fs-perf-3)
	var full := PackedByteArray()    # ... 1 = full for this _beds_gen (counts only rise inside one gen)
	var at := -1                     # the tick it was built for
	var epoch := -1
	var n := -1
	var gen := -1
var _rf := [RefugeList.new(), RefugeList.new()]   # look.gd: [a step's, a look's]
var _reach_memo := {}            # derived: _enclosed / _cut_off / _gather_reach answers, [answer, change no., ...]
var _reach_area_memo := {}       # derived (simfix4): _gather_reach key -> [Pathfind.area_sig, starts, result]
## perf5: the building changes the memo above has not checked yet live in the world's change log (MP-CORE: moved to
## `world.chg` / `world.chg_base`, so the memo also sees the other colonies' buildings come and go; `_note_change`,
## `_still`). Before perf5, every building change cleared the whole memo, so the next worker of every gatherer
## re-flooded its range (2-4 ms steps) and the place command's own site was cold whenever another building went down
## first.
## MP-CORE perf: `_still` and the memo stamps read only these two members, never `world.chg` / `world.chg_base`: they
## run for every memo hit, and a member read costs a fraction of a read through `world` (main read members here too).
## `_chg` IS world.chg (the same Array object: world.chg is never reassigned, `_note_change` trims it in place), so
## every colony sees every append. `_chg_base` mirrors world.chg_base: every change of it goes through _set_chg_base,
## which sets the world's, this colony's and every colony in `others`'. sync_chg (colony _init, Sim._wire_others)
## takes both from the world again.
var _chg: Array = []
var _chg_base := 0
var _sum_memo := {}              # derived: _sums_kept's lists and their sums
static var reach_verify := false  # perf5 (tests/bench): every answer the memo keeps across a change is also
                                  # recomputed from scratch and compared (reach_stats[3] counts mismatches)
static var reach_stats := PackedInt64Array([0, 0, 0, 0, 0])   # debug/bench: [kept across changes, recomputed
                                  # after a change, misses (no entry), verify mismatches, gather entries patched]
static var strand_stats := PackedInt64Array([0, 0])   # debug/tests (v0.2.1 Bug 14): [failed wander/home walks,
                                  # home walks started]
static var prof_on := false       # simfix4 (balance tooling): time step()'s parts into `prof` (usec, last step):
static var prof := PackedInt64Array([0, 0, 0, 0])   # [1 s block before _tick_s3, _tick_s3, agents, whole step]

static var _ring_cache: Array = []
var _gcand := {}                 # perf5 (derived, never saved): 2*id (+1) -> [centre, radius, range stamp, tab, ring indices,
                                 # the square's terrain, its chunks' edit_ver + load_ver (lane cit-perf)]
static var _ring_sl := {}            # perf5 (derived): radius -> _rings(radius)
static var _ring_inv := {}           # lane cit-perf (derived): radius -> _ring_index(radius)
static var _pass_bytes := PackedByteArray()   # lane cit-perf (derived): _pass_tab()
const ENC_WIN := 16                  # lane cit-perf: _enclosed_calc's grid margin round the footprint (tiles)
const _N4X := [1, -1, 0, 0]          # lane cit-perf: 4-way neighbour order of the floods (+x, -x, +y, -y)
const _N4Y := [0, 0, 1, -1]

# --- Setup ---------------------------------------------------------------------------

func _init(p_world, p_rng: RandomNumberGenerator) -> void:
	world = p_world
	if p_world != null:
		_dk = p_world.decks
	rng = p_rng
	var pr = PlanetRules.of(p_world)   # lane planet-rules
	pl_work = pr.work_pct
	pl_even = pr.step[0]
	pl_odd = pr.step[1]
	pl_diag = pr.step[2]
	tech.levels_switch_on()      # v0.2.4 LV-B: building levels are part of the game (their research rows show)
	ColonyArmy.arms_init(self)   # v0.2.1 L5: empty armoury + arms market
	sync_chg()

## MP-CORE: the change-log mirrors (`_chg`, `_chg_base`) from the world again (colony _init, Sim._wire_others).
func sync_chg() -> void:
	if world == null:
		return
	_chg = world.chg
	_chg_base = world.chg_base

## MP-CORE: world.chg_base and its mirror on this colony and every colony in `others` (the only writer of it).
func _set_chg_base(v: int) -> void:
	world.chg_base = v
	_chg_base = v
	for o in others:
		o._chg_base = v

## Lands the colony next to the hero: a supply crate (first storage) and the colonists.
func land(hero: Vector2i) -> void:
	var crate := Vector2i(-1, -1)
	for off: Vector2i in _rings(6):
		if maxi(absi(off.x), absi(off.y)) < 2:
			continue
		var p := Vector2i(posmod(hero.x + off.x, Defs.WORLD_W), hero.y + off.y)
		if world.passable(p.x, p.y):
			crate = p
			break
	if crate.x < 0:
		crate = Vector2i(posmod(hero.x + 2, Defs.WORLD_W), hero.y)
	home = crate
	var b := _new_building("crate", crate.x, crate.y)
	b["done"] = true
	_add_building(b)
	if cit_host == null:     # citizens: the landing party and its supplies arrive on the first step (host_colony)
		for r in Defs.RES_COUNT:
			stock[r] = Defs.START_STOCK[r]
		add_colonists(Defs.START_COLONISTS)
	eat_timer = Defs.EAT_INTERVAL / maxi(1, agents.size())
	# perf5 (time only): label the ground round the landing now, at game start, not inside tick 0 (the herd-spot
	# check by the colony, spots 16-40 tiles out, and the first sites' checks relabelled 1-9 chunks there, ~0.3-1 ms
	# each on the cloud runner). Pathfind's labels are a pure function of the world; this only fills its cache.
	var st: Array = []
	for k in _ring_goals(b):
		st.append(Defs.key_tile(k))
	if not st.is_empty():
		Pathfind.area_sig(world, st, Rect2i(home.x - 40, home.y - 40, 81, 81))

## v0.3.1 away (Sim._relief): a new landing party for a town with nobody left. Everything that stands stays; they are
## not hungry. True when somebody found a place to stand.
func land_again() -> bool:
	if cit_host != null:
		cit_host.land_again()
	else:
		add_colonists(Defs.START_COLONISTS)
	if agents.is_empty():
		return false
	relief = 0
	hunger = 0
	eat_timer = Defs.EAT_INTERVAL / agents.size()
	return true

## Adds n colonists on free tiles around the crate (landing; bench).
## v0.2.1 Bug 14: tiles joined to the crate first (crate_reach), the old rule only for any still short.
func add_colonists(n: int) -> void:
	var placed := 0
	for pass_no in 2:
		for off: Vector2i in _rings(8):
			if placed >= n:
				return
			var p := Vector2i(posmod(home.x + off.x, Defs.WORLD_W), home.y + off.y)
			if off == Vector2i.ZERO or not world.passable(p.x, p.y):
				continue
			if pass_no == 0 and not crate_reach(p, 10):
				continue
			placed += _add_colonist_at(p)

## One colonist on p unless someone stands there (add_colonists). 1 = added.
func _add_colonist_at(p: Vector2i) -> int:
	for a in agents:
		if _agent_tile(a) == p:
			return 0
	agents.append(_new_agent(p))
	if cit_host != null:
		cit_host.added(agents[-1], 0)   # citizens: a settler founds a household
	return 1

func _new_agent(p: Vector2i) -> Dictionary:
	var x := p.x * Defs.SUB + Defs.SUB / 2
	var y := p.y * Defs.SUB + Defs.SUB / 2
	var a := {"id": next_id, "x": x, "y": y, "px": x, "py": y, "b": 0, "carry": -1, "amt": 0,
		"path": [], "task": {}, "work": 0, "wait": 0}
	a.merge(_agent_v3(), true)
	a.merge(Families.arrival_fields(tick, a.id), true)   # lane families: "born" tick + life stage "ls" (arrives an adult)
	if families != null: a.born += families.rest_left    # (as everybody else's while the player is away)
	next_id += 1
	return a

## Stage 1B colonist fields: health, seconds out in the cold, downed (Chill), the shelter
## they have a place in (id) and whether they are inside it.
static func _agent_v3() -> Dictionary:
	return {"hp": Defs.COLONIST_HP, "cold": 0, "down": false, "sh": 0, "inside": false}

func _new_building(kind: String, x: int, y: int) -> Dictionary:
	var d: Dictionary = Defs.bdef(kind)
	var b := {"id": next_id, "kind": kind, "x": posmod(x, Defs.WORLD_W), "y": y,
		"w": d.size.x, "h": d.size.y, "done": false, "progress": 0,
		"delivered": Defs.zeros(), "incoming": Defs.zeros(),
		"out": Defs.zeros(), "out_res": Defs.zeros(), "inp": Defs.zeros(), "inp_inc": Defs.zeros(),
		"workers": 0, "skip": [], "field": []}
	if kind == "ranch":
		b.merge(_ranch_fields())
	next_id += 1
	return b

## Ranch state: sheep in the pen, breeding progress (s), unshorn fleeces, wool growth (sheep-s),
## and how many grazers workers are leading in right now.
static func _ranch_fields() -> Dictionary:
	return {"herd": 0, "breed": 0, "fleece": 0, "wool_t": 0, "herd_inc": 0}

func _add_building(b: Dictionary) -> void:
	var was_open := true
	for t in footprint(b):
		var p := Defs.key_tile(t)
		if not world.passable(p.x, p.y):
			was_open = false
	var crate0 = buildings[0] if not buildings.is_empty() else null
	buildings.append(b)
	_by_id[b.id] = b
	if b.kind == Outp.KIND:
		Outp.on_change(self, b)   # v0.2.3 outposts: the claim exists from the blueprint
		_op_reset()               # v0.2.3 outposts (lane out-colony): claim lookups of buildings start over
	_bld_epoch += 1            # fs-perf-2: _refuge's housing list rebuilds
	_bld_changed()
	for t in footprint(b):
		world.blocked[t] = b.id
	_note_change(b, true, was_open, crate0)

## Army wave 1 (walls.gd hooks): a wall piece enters (on) or leaves world.blocked at (tx, ty), logged like a 1x1
## building so the path and reach caches see it. Gates never enter (colonists walk through them).
func wall_block(tx: int, ty: int, on: bool) -> void:
	var t := Defs.tkey(tx, ty)
	var crate0 = buildings[0] if not buildings.is_empty() else null
	var b := {"x": posmod(tx, Defs.WORLD_W), "y": ty, "w": 1, "h": 1}
	if on:
		var was_open: bool = world.passable(tx, ty)
		world.blocked[t] = WALL_BLOCK
		_note_change(b, true, was_open, crate0)
	elif int(world.blocked.get(t, 0)) == WALL_BLOCK:
		world.blocked.erase(t)
		_note_change(b, false, world.passable(tx, ty), crate0)

## Army wave 1 (defences H10): this colony's colonists walk through its own unlocked gates (gates never enter
## world.blocked, see wall_block); a LOCKED gate is shut to them like a wall. The gate-lock command calls this (not
## walls.set_locked directly) so the gate enters / leaves world.blocked with it. False when (tx, ty) holds no gate of
## this colony. Path cost is untouched: no walls / no locked gate = no new check anywhere.
func gate_lock(tx: int, ty: int, on: bool) -> bool:
	if walls.is_empty() or not walls.set_locked(tx, ty, on):
		return false
	wall_block(tx, ty, on)
	return true

## Defences H10 query: can a colonist of this colony stand on (tx, ty) as far as this colony's walls go (own unlocked
## gate yes; wall, tower, locked gate no; no piece yes). Same answer as walls.passable(tx, ty, own faction).
func colonist_passes_wall(tx: int, ty: int) -> bool:
	return walls.is_empty() or walls.passable(tx, ty, AD.player_faction(pid))

# --- Queries (also used by the UI; read-only) ---------------------------------------------

func building(id: int):
	return _by_id.get(id)

static func def(kind: String) -> Dictionary:
	return Defs.bdef(kind)

## v0.2.4 LV-B2: a road tile under a growing lot comes up, refunded (Levels._grow; Levels can't preload Industry).
func unroad(x: int, y: int) -> void:
	Industry._unroad(self, x, y)

func footprint(b: Dictionary) -> Array:
	var out: Array = []
	for oy in b.h:
		for ox in b.w:
			out.append(Defs.tkey(b.x + ox, b.y + oy))
	return out

func center(b: Dictionary) -> Vector2i:
	return Vector2i(posmod(b.x + b.w / 2, Defs.WORLD_W), b.y + b.h / 2)

## A sandbox town that never runs out: only the home town. A base on another planet keeps the rest of the sandbox (all
## known, sites done at once) but holds what a ship brought, like any base: 230 goods landed, and it said 270,000.
func endless() -> bool:
	return sandbox and world.is_home()

func capacity() -> int:
	if _cap_hold >= 0:
		return _cap_hold          # lane dawn: inside one idle search (see _think)
	if endless():
		return SANDBOX_CAPACITY   # lane sandbox: storage never fills
	var on := cit_host != null     # citizens (lane cit1b): the party's crate and home pantries in the same pass
	# Capacity changes only when a building changes (_bld_key), Big storage is researched or the party's crate changes.
	var slot := Look.on
	var key := _bld_key()
	var big := int(tech.has("big_storage"))   # the one node store_bonus reads
	var crate: int = int(cit_host.crate_store) if on else -1
	if _cap_key2[slot] == key and _cap_big2[slot] == big and _cap_crate2[slot] == crate:
		if cache_verify:
			_verify_kept("capacity", _cap2[slot], _capacity_walk(on))
		return _cap2[slot]
	if cache_verify:
		cache_stats[1] += 1
	var c := _capacity_walk(on)
	_cap2[slot] = c
	_cap_key2[slot] = key
	_cap_big2[slot] = big
	_cap_crate2[slot] = crate
	return c

func _capacity_walk(on: bool) -> int:
	var c := 0
	var wh = null
	var n_wh := 0
	var crate_x := maxi(0, int(cit_host.crate_store) - _store_of("crate")) if on else 0
	for b in buildings:
		if b.done:
			if b.has("lv"):   # LV-B2: a storage level's own store + Big storage (homes keep their kind's pantry)
				c += int(Levels.row(b).get("store", 0)) + Industry.store_bonus(self, b)
				if on:
					c += int(DefsCit.PANTRY.get(b.kind, 0))
				continue
			c += _store_of(b.kind)
			if b.kind == "warehouse":   # the only kind Industry.store_bonus adds to (the same for each)
				wh = b
				n_wh += 1
			elif on:
				c += crate_x if b.kind == "crate" else int(DefsCit.PANTRY.get(b.kind, 0))
	if wh != null:
		c += n_wh * Industry.store_bonus(self, wh)
	return c

## What building b adds to capacity() (the same sums as its walk): its level's own store, Big storage and a pantry.
func capacity_of(b: Dictionary) -> int:
	if not b.done:
		return 0
	var n: int = int(Levels.row(b).get("store", 0)) if b.has("lv") else _store_of(b.kind)
	return n + Industry.store_bonus(self, b) + (int(DefsCit.PANTRY.get(b.kind, 0)) if cit_host != null else 0)

## Lane dawn: a kind's "store" from Defs (kinds and their defs never change at run time; read by capacity()).
static var _store_kind := {}

static func _store_of(kind: String) -> int:
	var v = _store_kind.get(kind)
	if v == null:
		v = int(def(kind).get("store", 0))
		_store_kind[kind] = v
	return v

func stock_total() -> int:
	var n := 0
	for v in stock:
		n += v
	return n

func storage_free() -> int:
	return capacity() - stock_total() - storage_incoming

static func is_food(r: int) -> bool:
	return int(Defs.MEAL_VALUE[r]) > 0

## Lane perf-city2: the goods is_food says yes to, in index order (Defs.MEAL_VALUE is constant).
static var _FOOD_RES: PackedInt32Array = _food_res()

static func _food_res() -> PackedInt32Array:
	var out := PackedInt32Array()
	for r in Defs.RES_COUNT:
		if is_food(r):
			out.append(r)
	return out

## Food units in storage (food, meat, bread).
func food_stored() -> int:
	var n := 0
	for r in Defs.FOOD_EAT_ORDER:
		n += stock[r]
	return n

## Storage slots kept for food (QA-1): colonists never fill them with other goods, so a store
## full of planks and stone can't starve the colony. FOOD_ROOM_PER_COLONIST per colonist (at
## least FOOD_ROOM_MIN), at most half the capacity.
func food_room() -> int:
	return mini(capacity() / 2, maxi(Defs.FOOD_ROOM_MIN, agents.size() * Defs.FOOD_ROOM_PER_COLONIST))

## Free storage colonists may fill with resource r: all of it for food; for anything else,
## what is left after the food room (minus the food already stored in it).
func room_for(r: int) -> int:
	var free := storage_free()
	if not is_food(r):
		free -= maxi(0, food_room() - food_stored())
	return maxi(0, free)

func idle_count() -> int:
	var n := 0
	for a in agents:
		if a.b == 0 and Families.can_work(a):   # lane families: children are not free workers
			n += 1
	return n

## Soldiers (army barracks B5) and couriers away with a letter still count: they take beds and food, but are not in
## `agents` (no labour).
func population() -> int:
	return agents.size() + couriers + (0 if mil == null else mil.heads())   # L5: crews count

## Work speed in percent (100 = normal). The single place that scales colonist output:
## hunger now; part B adds cold/night/storm modifiers here.
func productivity() -> int:
	var pop := maxi(1, agents.size())
	return maxi(Defs.HUNGER_FLOOR[difficulty], 100 - Defs.HUNGER_STEP[difficulty] * hunger / pop)

## How many colonists finished housing (shelters, houses) can take in at night (protection
## from cold/storms). Same number as housing_capacity() (stage 2: every bed shelters).
func shelter_capacity() -> int:
	return housing_capacity()

## Beds in finished housing (shelter 4, house 6, stone house 12): the population growth cap.
func housing_capacity() -> int:
	var n := 0
	for b in buildings:
		if b.done:
			n += int(Levels.row(b).get("beds", 0))   # LV-B2: a home's beds at its level
	return n

static func is_housing_kind(kind: String) -> bool:
	return Defs.bdef(kind).has("beds") or Levels.family(kind) == "homes"   # LV-C: the level row (homes family)

## Meals the stored food would feed (bread 3, meat 2, plain food 1), plus the meal in hand.
func food_meals() -> int:
	var n := meal_credit
	for r in Defs.FOOD_EAT_ORDER:
		n += maxi(0, stock[r] - stock_reserved[r]) * int(Defs.MEAL_VALUE[r])
	return n

## Seconds until the next settler arrives, or -1 if growth is stalled (no free bed, hungry or
## not enough spare food). For the HUD.
func growth_eta() -> int:
	var rate := growth_rate()
	if rate <= 0:
		return -1
	return maxi(0, (growth_target() - growth + rate - 1) / rate)

## Growth points banked per second (lead decision 12-05, HYBRID growth): 0 when growth is stalled
## (no free bed, or anyone hungry); GROWTH_RATE_FED for a fed colony (the fallback timer, so a
## food-poor map still grows); GROWTH_RATE_SURPLUS with a food surplus (stored meals >=
## GROWTH_MEALS_PER_COLONIST per colonist). Lane cit-idle4 (citizens, idle_mode bit 256): also 0 while
## anyone has no bed tonight (CitHost.rough_sleepers: family homes sleep only their family, so their
## spare beds are no room for a settler; round 4 player s11 lost 13 such settlers outside). With bit 4096 too
## (round 4b, default s11 Hard: with nobody outside a settler still came to no bed, founded a family that could site
## no home, and died in the next storm; then the next one came, 9 times): only while a newcomer bed waits for him.
## SPACE: a town on another planet with nobody in it gets nobody either: its owner sends people by ship (Sim._relief).
func growth_rate() -> int:
	var pop := population()
	if pop == 0 and not world.is_home():
		return 0
	if pop >= Defs.POP_MAX or housing_capacity() <= pop or hunger != 0:
		return 0
	if cit != null and (int(cit.idle_mode) & 256) != 0:
		if (int(cit.idle_mode) & 4096) != 0:
			if int(cit_host.newcomer_beds()) <= 0:
				return 0
		elif int(cit_host.rough_sleepers()) > 0:
			return 0
	if food_meals() >= pop * Defs.GROWTH_MEALS_PER_COLONIST:
		return Defs.GROWTH_RATE_SURPLUS
	return Defs.GROWTH_RATE_FED

## Growth points per settler: GROWTH_SECONDS at the surplus rate.
func growth_target() -> int:
	return int(Defs.GROWTH_SECONDS[difficulty]) * Defs.GROWTH_RATE_SURPLUS

func _can_grow() -> bool:
	return growth_rate() > 0

## True if a tile is within warmth range of a finished campfire.
func near_campfire(t: Vector2i, radius: int = Defs.WARM_RADIUS) -> bool:
	for b in buildings:
		if b.done and b.kind == "campfire" and Defs.tile_dist(t, Vector2i(b.x, b.y)) <= radius:
			return true
	return false

## Lane late-fast: something the kept answers read has changed (see _bver).
func _bld_changed() -> void:
	_bver += 1
	_ss_memo = -1

## The one way to write a building's level (-1 = none, its kind says it all): what is kept is made again. A new kind
## goes in before the call. tests/test_kept_writers.gd fails on a level written past it.
func set_lv(b: Dictionary, to: int) -> void:
	if to < 0:
		b.erase("lv")
	else:
		b.lv = to
	_bld_changed()

## The length is in it as a second look: a list changed behind _bld_changed's back is seen when its size moves.
func _bld_key() -> int:
	return (_bver << 24) | buildings.size()

## cache_verify: a kept answer against the fresh one.
func _verify_kept(what: String, kept, fresh) -> void:
	cache_stats[0] += 1
	if kept != fresh:
		cache_stats[2] += 1
		printerr("KEPT WRONG %s tick %d pid %d" % [what, tick, pid])
		if cache_wrong.size() < 8:
			cache_wrong.append("%s tick %d pid %d: kept %s, fresh %s" % [what, tick, pid, str(kept).left(90), str(fresh).left(90)])

## Every finished campfire's tile, in building order. Lane late-fast: kept until a building changes; callers only
## read the Array (it is read-only) and may hold it: a change makes a new one.
func campfire_tiles() -> Array:
	var on := Look.on
	var key := _bld_key()
	if _fires_key2[on] == key:
		if cache_verify:
			_verify_kept("campfire_tiles", _fires2[on], _campfires())
		return _fires2[on]
	if cache_verify:
		cache_stats[1] += 1
	var out := _campfires()
	out.make_read_only()
	_fires2[on] = out
	_fires_key2[on] = key
	return out

## Lane late-fast: the short lists an idle colonist's search walks instead of every building (idle_blds()[...]), all in
## building order: sites not finished / finished kinds that can hold output / finished priority-1 recipe buildings /
## finished high-priority ones / finished priority-1 ones that take inputs / finished low-priority ones. They leave out
## only buildings the search passed over by a test that reads and does nothing else, so it finds the same work. Kept
## until a building or its priority changes (Automation.set_rule); what moves by itself is still asked in the search.
enum { IB_OPEN, IB_OUT, IB_FEED, IB_HIGH, IB_NORMAL, IB_LOW }

func idle_blds() -> Array:
	var on := Look.on
	var key := _bld_key()
	if _ib_key2[on] == key:
		if cache_verify:
			_verify_kept("idle_blds", _ids_of(_ib2[on]), _ids_of(_idle_lists()))
		return _ib2[on]
	if cache_verify:
		cache_stats[1] += 1
	var out := _idle_lists()
	_ib2[on] = out
	_ib_key2[on] = key
	return out

func _idle_lists() -> Array:
	var out: Array = [[], [], [], [], [], []]
	for b in buildings:
		if not b.done:
			out[IB_OPEN].append(b)
			continue
		var d := def(b.kind)
		if int(d.cap) != 0:
			out[IB_OUT].append(b)
		match Automation.prio(b):
			0:
				out[IB_LOW].append(b)
			1:
				if d.has("recipe"):
					out[IB_FEED].append(b)
				if Automation._kind_inputs(b.kind) != 0:
					out[IB_NORMAL].append(b)
			2:
				out[IB_HIGH].append(b)
	return out

static func _ids_of(lists: Array) -> Array:
	var out: Array = []
	for l in lists:
		var ids: Array = []
		for b in l:
			ids.append(int(b.id))
		out.append(ids)
	return out

func _campfires() -> Array:
	var out: Array = []
	for b in buildings:
		if b.done and b.kind == "campfire":
			out.append(Vector2i(b.x, b.y))
	return out

func agent(id: int):
	for a in agents:
		if a.id == id:
			return a
	return null

func sheltered_count() -> int:
	var n := 0
	for a in agents:
		if a.inside:
			n += 1
	return n

func downed_count() -> int:
	var n := 0
	for a in agents:
		if a.down:
			n += 1
	return n

## Colonists with a bed in this housing. Counted once per tick (O(pop)), then kept current by
## move_bed as beds are taken and come free, so the dusk rush costs O(pop) not O(pop x housing x pop).
func _slots_used(shelter_id: int) -> int:
	if _beds_tick != tick:
		_beds_tick = tick
		_beds_gen += 1
		_beds.clear()
		for a in agents:
			if a.sh != 0:
				_beds[a.sh] = int(_beds.get(a.sh, 0)) + 1
	return int(_beds.get(shelter_id, 0))

## Lane kept-fix: a's trip to its bed failed (no way there, or a night on the island). The bed is free again, in this
## tick's count too, so whoever asks next gets it.
func drop_bed(a: Dictionary) -> void:
	move_bed(a, 0)

## a's bed is in building `to` from now on (0 = none). Every change of a.sh inside a tick goes through here, so the
## tick's count stays right for the old house and the new one; one int test while nobody has counted yet.
func move_bed(a: Dictionary, to: int) -> void:
	if _beds_tick == tick and a.sh != to:
		if a.sh != 0:
			_beds[a.sh] = maxi(0, int(_beds.get(a.sh, 0)) - 1)
			_beds_gen += 1      # houses marked full are looked at again
		if to != 0:
			_beds[to] = int(_beds.get(to, 0)) + 1
	a.sh = to

## The end of a step (sim.gd _forget_tick): every answer kept for one tick is asked anew from here on. A new memo
## stamped with colony.tick belongs in this list (tests/test_mirror.gd).
func forget_tick() -> void:
	_beds_tick = -1
	for rf in _rf:
		rf.at = -1
	if orders != null:
		orders.forget_tick()
	if arms_market != null:
		arms_market.want_tick = -1
	if cit_host != null:
		cit_host.forget_tick()

## Food straight into the stockpile (capped by storage). Returns what fitted. (Stage 1B hunting
## used this; stage 2 hunting fills the hero's pack with meat instead.)
func add_food(n: int) -> int:
	var got := mini(n, maxi(0, capacity() - stock_total() - storage_incoming))
	stock[R.FOOD] += got
	if cit != null:
		cit.deposit(0, R.FOOD, got)       # citizens: goods from outside the hauling are public
	produced[R.FOOD] += n
	return got

## Put n of resource r into storage, as much as fits. Returns what went in. `carrier` (citizens only): the agent whose
## load this is; its goods are credited to their owner (lane cit1b), else they are public.
func deposit(r: int, n: int, carrier = null) -> int:
	var got := mini(n, maxi(0, storage_free()))
	if got > 0:
		stock[r] += got
		if cit != null:
			if carrier != null:
				_credit_load(carrier, r, got)
			else:
				cit.deposit(0, r, got)
	return got

## Citizens (lane cit1b): a carried load reaching storage is credited to its owner `a.co`. New goods pay the levy;
## goods that came out of the owner's own claim (`a.cl` 1: a delivery that was cancelled or did not fit) do not,
## since they paid it when they first came in.
func _credit_load(a: Dictionary, r: int, n: int) -> void:
	if int(a.get("cl", 0)) == 1:
		cit.redeposit(int(a.get("co", 0)), r, n)
	else:
		cit.deposit(int(a.get("co", 0)), r, n)

## QA-2: deposit from outside the colony's own hauling (the hero's pack, the /give cheat): as much
## as fits in room_for(r), so non-food goods never fill the food room (seed 11 never grew: storage
## full to the last slot, food stuck below the growth threshold). Returns what went in.
func deposit_goods(r: int, n: int) -> int:
	var got := mini(n, room_for(r))
	if got > 0:
		stock[r] += got
		if cit != null:
			cit.deposit(0, r, got)
		note_moved(r, -got)
	return got

## SPACE: what was carried out of this town less what was carried in, by resource (people: key RES_COUNT), since the
## diary of its planet last looked (sim/space/books.gd): a town that sleeps does not use or make it every day. Never
## noted at home, where nobody keeps a diary. Not saved: the diary takes it over at the end of every tick and of every
## turn's orders (sim/space/universe.gd), so it is empty at every save and hash.
var moved := {}

func note_moved(r: int, n: int) -> void:
	if n != 0 and not world.is_home():
		moved[r] = int(moved.get(r, 0)) + n

## withdraw() for whoever carries it out of the town: a ship, a trader, a letter, the hero's pack.
func hand_out(r: int, n: int) -> int:
	var got := withdraw(r, n)
	note_moved(r, got)
	return got

## Take up to n of resource r out of storage (unreserved goods only). Returns what came out.
func withdraw(r: int, n: int) -> int:
	var got := mini(n, maxi(0, stock[r] - stock_reserved[r]))
	if cit != null:
		got = cit.take(0, r, got)        # citizens: only the public share leaves this way
	if got > 0:
		stock[r] -= got
	return got

## Army wave 1 (raids loot, relations H7 theft): goods taken out of storage by force. Removes up to `want` of Defs.Res
## `r` from `stock` (never below 0) and returns what it took. Thieves ignore promises: reserved goods can go too, and
## `stock_reserved` is left as it is, exactly like a hauler's pickup whose stock vanished (it takes mini(n, stock[r])
## and releases its whole reservation), so every reservation still unwinds to 0. Citizens: the public share goes
## first, then households (Citizens.lose). What families offered in a running market is nobody's to take: it is in no
## claim, and the market gives it back whole.
func stock_take(r: int, want: int) -> int:
	if r < 0 or r >= stock.size():
		return 0
	var got := mini(want, int(stock[r]))
	if cit != null:
		got = mini(got, int(stock[r]) - int(cit.in_market(r)))      # lane estate-fix: goods on offer are out of reach
	if got <= 0:
		return 0
	stock[r] -= got
	if cit != null:
		cit.lose(r, got)
	note_moved(r, got)
	return got

## A finished storage building (crate, storage, warehouse) by id, else null.
func storage_building(id: int):
	var b = building(id)
	if b == null or not b.done or not def(b.kind).has("store"):
		return null
	return b

## Chebyshev tiles from a tile to the nearest tile of a building's footprint.
func dist_to_building(p: Vector2i, b: Dictionary) -> int:
	var dx := Defs.wrap_dx(p.x, b.x)
	var ex := 0
	if dx < 0:
		ex = -dx
	elif dx >= b.w:
		ex = dx - b.w + 1
	var ey := 0
	if p.y < b.y:
		ey = b.y - p.y
	elif p.y >= b.y + b.h:
		ey = p.y - b.y - b.h + 1
	return maxi(ex, ey)

func _event(msg: String) -> void:
	events.append(msg)
	event_to.append(pid)   # MP-CORE: colony messages go to this colony's player
	if events.size() > 20:
		events.pop_front()
		if not event_to.is_empty():
			event_to.pop_front()

## MP-CORE (net/MP_CONTRACT.md 4): a seed salted by this colony's pid, so neighbours don't mirror each other.
## pid 0 gets `base` unchanged (single player, old saves, fixtures).
func salted_seed(base: int) -> int:
	if pid == 0:
		return base
	return posmod(base + pid * 0x632BE59BD9B4E019, 0x7fffffffffff)

## MP-CORE (plan bug 4, shared trees): true if another colony's worker has tile `tk` reserved. Callers test
## `others.is_empty()` first (once per search), so single player never comes here, and call it last, only for the
## tile they would take.
func reserved_by_other(tk: int) -> bool:
	for o in others:
		if o.reserved.has(tk):
			return true
	return false

## Damage a colonist. Hard: at 0 hp they die (now, or when `defer`, by the caller; returns
## true). Chill/Peaceful: at 0 hp they are downed instead and never die.
func hurt(a: Dictionary, dmg: int, cause: String, defer: bool = false) -> bool:
	if dmg <= 0 or a.hp <= 0 and difficulty == Defs.Difficulty.HARD:
		return false
	a.hp -= dmg
	if a.hp > 0:
		return false
	if difficulty == Defs.Difficulty.HARD:
		if cit_jobs and families != null and families.clinic_save(self, a, cause):
			cit.count_stat("clinic_saves")   # v0.2.1 jobs (lane v021-hooks): a clinic pulls them through (jobs on only)
			return false
		if not defer:
			_kill(a, cause)
		return true
	a.hp = 0
	if not a.down:
		a.down = true
		_event("A colonist is down (%s). They recover in a shelter." % cause)
	return false

## v0.3.1 away: people or buildings that came or went, for the "While you were away" book of this town's player
## (sim/away_book.gd; it counts only while he is offline).
func note_away(kind: String, n: int = 1, cause: String = "") -> void:
	var ph = port_host
	if ph != null and ph.has_method("note_away"):
		ph.note_away(pid, kind, n, cause)

## Somebody died: the town log's line (before the household forgets them) and the book.
func note_death(a: Dictionary, cause: String) -> void:
	note_away("died", 1, cause)
	if cit_host != null and cit_host.has_method("died"):
		cit_host.died(a, cause)

func _kill(a: Dictionary, cause: String) -> void:
	_release(a)
	_load_left(a)
	if a.b != 0:
		var b = building(a.b)
		if b != null:
			b.workers -= 1
	agents.erase(a)
	note_death(a, cause)
	if cit_host != null:
		cit_host.removed(a)              # citizens: the household loses a member
	if families != null: families.on_death(self, a, cause)   # lane families: yearly counts, migrant pull
	_event("A colonist died (%s). %d left." % [cause, agents.size()])

## Lane estate-fix: goods out of a claim (a.cl 1: a family's materials on the way to its site) are not lost with who
## carried them: they go back to storage in the owner's name, and what does not fit lies where the carrier fell.
func _load_left(a: Dictionary) -> void:
	if cit == null or a.carry < 0 or a.amt <= 0 or int(a.get("cl", 0)) != 1:
		return
	a.amt -= deposit(a.carry, a.amt, a)
	if a.amt > 0 and Hauling.is_ground_res(a.carry):
		ground.drop(self, a.carry, a.amt, _agent_tile(a))
	a.carry = -1
	a.amt = 0

## "" if a building of this kind can go at (x, y) (top-left tile), else why not.
## v0.2.4 wire: `lv` >= 0 = a level placed directly (Levels.place_as already ran: the kind is the one built): the
## level's gates and its lot size (3x3 from L2, doc 3.9). -1 = the kind's own row, as before.
func placement_error(kind: String, x: int, y: int, lv: int = -1) -> String:
	if not Defs.has_kind(kind) or not def(kind).get("buildable", true):
		return "unknown building"
	if lv >= 0:
		var le := Levels.place_level_error(self, kind, lv)
		if le != "":
			return le
		if Levels.needs_district(kind, lv):     # the upgrade's own rule: no way round it by placing at level 7
			var ls := Levels.size(kind, lv)
			if not Levels.in_district(self, x, y, ls.x, ls.y):
				return Levels.NO_DISTRICT
	if Defs.BUILDINGS_ARMY.has(kind):       # army wave 1 (H14): pieces go through the wall tool; tech locks
		if Defs.is_army_piece(kind):
			return "placed with the wall tool"
		var at: String = String(def(kind).get("tech", ""))
		if at != "" and not tech.unlocked(at):
			return "locked: research %s first" % tech.name_of(at)
	if (Defs.is_transport_kind(kind) or Defs.BUILDINGS_SPACE.has(kind) or Defs.is_town_plant(kind)) \
			and not tech.kind_unlocked(kind):   # v0.2.3 transport: dock / harbour / airport; SPACE: launch pad; the town plants
		return "locked: research %s first" % tech.name_of(String(def(kind).get("tech", "")))
	var wr := works_refused(kind)
	if wr != "":
		return wr
	var e3 := Industry.placement_error(self, kind, x, y)   # stage 3: tech locks, mines on deposits
	if e3 != "":
		return e3
	var is_op := kind == Outp.KIND   # v0.2.3 outposts (sim/outposts.gd): rules 1-3 for the outpost itself
	if is_op:
		var oe: String = Outp.outpost_error(port_host, self, x, y)
		if oe != "":
			return oe
	var remote := is_op              # v0.2.3 outposts: the site is outside the home square (in an own claim)
	var s: Vector2i = def(kind).size if lv < 0 else Levels.size(kind, lv)
	for oy in s.y:
		for ox in s.x:
			var tx := x + ox
			var ty := y + oy
			if not is_op and Defs.tile_dist(Vector2i(posmod(tx, Defs.WORLD_W), ty), home) > Defs.COLONY_RADIUS:
				var ce: String = Outp.claim_tile_error(self, kind, tx, ty)   # "too far from the colony" outside claims
				if ce != "":
					return ce
				remote = true
			if not Defs.is_passable(world.tile(tx, ty)):
				return "blocked by terrain"
			if world.blocked.has(Defs.tkey(tx, ty)):
				return "overlaps a building"
			if not world.decks.is_empty() and world.decks.has(Defs.tkey(tx, ty)):   # v0.2.2: keep bridges clear
				return "on a bridge"
			if civs != null and civs.owner_at(tx, ty) >= 0:   # lane civs
				return "belongs to %s" % civs.civ_name(civs.owner_at(tx, ty))
	if Defs.is_transport_kind(kind):   # v0.2.3 transport: shoreline / open water / runway, clear of bridges
		var ts := transport_site(kind, x, y)
		if ts.e != "":
			return ts.e
	# QA-1: a gatherer with nothing to gather, a farm with no soil, a site nobody can reach.
	var d := def(kind)
	if d.has("gather"):
		var n := gather_tiles(kind, x, y)     # simfix4: only tiles colonists can walk to from the building count
		if n < Defs.GATHER_MIN_TILES:   # QA-2: seed 8's woodcutter went down with 1 tree in range
			var what: String = GATHER_WORDS.get(kind, "resources")
			var all := gather_count(kind, x, y, false)
			if all == 0:
				return "no %s in range" % what
			if n == 0:
				return "colonists can't reach the %s in range" % what
			if all > n:
				return "only %d reachable %s in range (needs %d)" % [n, what, Defs.GATHER_MIN_TILES]
			return "only %d %s in range (needs %d)" % [n, what, Defs.GATHER_MIN_TILES]
	if kind == "farm" and lv < Levels.FARM_INDOOR and _pick_field({"x": posmod(x, Defs.WORLD_W), "y": y, "w": s.x, "h": s.y, "kind": kind, "lv": maxi(lv, 1)}).is_empty():
		return "no soil for fields here"
	if remote:
		var re: String = Outp.site_reach_error(self, kind, x, y, s)   # v0.2.3 outposts: reach rule for a site in a claim
		return outpost_short() if re == "" and is_op else re
	if _enclosed(posmod(x, Defs.WORLD_W), y, s) or _cut_off(posmod(x, Defs.WORLD_W), y, s):
		return "colonists can't reach it"
	return ""

## words-1222: an outpost is far away, so it is not started while the town's store has none at all of a good it costs
## (a part of it is enough to start): "no stone, an outpost needs 20" ("" = fine). Sim state only, so every machine agrees.
func outpost_short() -> String:
	if endless():
		return ""
	var cost := outpost_cost()
	for r in cost.size():
		if int(cost[r]) > 0 and _town_held(r) <= 0:
			return "no %s, an outpost needs %d" % [Defs.RES_NAMES[r], int(cost[r])]
	return ""

func _town_held(r: int) -> int:
	return int(stock[r] if cit_host == null else cit_host.cit.held(0, r))

const LOGS_PER_STONE := 2    # stone-dry: what an outpost's stone costs in logs when the town can get none

## stone-dry: what an outpost started now costs. Its stone part is paid in logs while the town's store lacks that stone
## and no place for a quarry is left near home (`rock.none`): without this a town at 0 stone could never reach rock
## again. The one answer for the placement check, the site and every price the player reads.
func outpost_cost() -> Array:
	var base: Array = Defs.bdef(Outp.KIND).cost
	if endless() or not rock.has("none") or _town_held(R.STONE) >= int(base[R.STONE]):
		return base
	var out := base.duplicate()
	out[R.LOGS] = int(base[R.LOGS]) + LOGS_PER_STONE * int(base[R.STONE])
	out[R.STONE] = 0
	return out

## Once an hour while no place for a quarry is left near home: an outpost site begun in stone pays the stone still missing
## in logs too, by the same rule as outpost_cost. What lies there or is on its way stays paid in stone.
func _sites_in_logs() -> void:
	for b in buildings:
		if b.done or b.kind != Outp.KIND:
			continue
		var cost: Array = Defs.cost_of(b)
		var miss: int = int(cost[R.STONE]) - int(b.delivered[R.STONE]) - int(b.incoming[R.STONE])
		if miss <= 0 or _town_held(R.STONE) >= miss:
			continue
		cost = cost.duplicate()
		cost[R.STONE] = int(cost[R.STONE]) - miss
		cost[R.LOGS] = int(cost[R.LOGS]) + LOGS_PER_STONE * miss
		b.cost = cost
		_event("Outpost: no rock left near home, so logs replace the %d stone still missing." % miss)

## Why that price is not the usual one ("" = it is).
func outpost_cost_why() -> String:
	var n := int(Defs.bdef(Outp.KIND).cost[R.STONE])
	return "" if int(outpost_cost()[R.STONE]) == n else "No rock left near home: logs replace the %d stone." % n

# --- v0.2.3 transport (sim/transport/API.md 2, 6) ----------------------------------------------------------------

const PORT_OPEN_WATER := 40      # a harbour needs this many water tiles within PORT_OPEN_R of its berth
const PORT_OPEN_R := 6
const PORT_STORE_R := 16         # a port this close (tiles, land tile to a finished store) is stock-side, else an outpost
const _RUNWAY := [Defs.Terrain.GRASS, Defs.Terrain.SAND, Defs.Terrain.DIRT, Defs.Terrain.GRAVEL]

## Where a dock / harbour / airport with its top-left at (x, y) berths and lands, and why it can't go there:
## {"e": "" or the refusal text, "berth": Vector2i, "land": Vector2i}. Dock ("shore"): one whole side of the footprint
## touches water. Harbour ("open_water"): the same, plus PORT_OPEN_WATER water tiles near the berth. Airport
## ("runway"): every footprint tile flat open ground (grass, sand, dirt, gravel); the berth is the runway's far end.
## Sides are tried north, south, west, east (fixed order: deterministic). The berth is the middle tile of the water
## side; the land tile is a free walkable tile on the far side (then any side). Berth and land are filled best-effort
## even with a refusal (a port whose shore changed after placing still gets a record).
func transport_site(kind: String, x: int, y: int) -> Dictionary:
	var d := def(kind)
	var s: Vector2i = d.size
	var how := String(d.get("place", ""))
	var wx := posmod(x, Defs.WORLD_W)
	var out := {"e": "", "berth": Vector2i(posmod(wx + s.x / 2, Defs.WORLD_W), y + s.y / 2), "land": Vector2i(-1, -1)}
	if TransportCore.touches_deck(world, Vector2i(wx, y), s):
		out.e = "too close to a bridge"
	if how == "runway":
		for oy in s.y:
			for ox in s.x:
				if not _RUNWAY.has(world.tile(wx + ox, y + oy)) and out.e == "":
					out.e = "needs a flat runway"
		out.berth = Vector2i(posmod(wx + s.x / 2, Defs.WORLD_W), y + s.y - 1)
		out.land = _port_land(wx, y, s, 0)
		if out.land.x < 0 and out.e == "":
			out.e = "colonists can't reach it"
		return out
	var side := -1
	for sd in 4:
		var all_w := true
		for t in _side_tiles(wx, y, s, sd):
			if world.tile(t.x, t.y) != Defs.Terrain.WATER:
				all_w = false
				break
		if all_w:
			side = sd
			break
	if side < 0:
		if out.e == "":
			out.e = "needs open water nearby" if how == "open_water" else "needs shoreline"
		out.land = _port_land(wx, y, s, 1)
		return out
	var st: Array = _side_tiles(wx, y, s, side)
	out.berth = st[st.size() / 2]
	if how == "open_water" and out.e == "":
		var n := 0
		for dy in range(-PORT_OPEN_R, PORT_OPEN_R + 1):
			for dx in range(-PORT_OPEN_R, PORT_OPEN_R + 1):
				if world.tile(out.berth.x + dx, out.berth.y + dy) == Defs.Terrain.WATER:
					n += 1
		if n < PORT_OPEN_WATER:
			out.e = "needs open water nearby"
	out.land = _port_land(wx, y, s, side ^ 1)
	if out.land.x < 0 and out.e == "":
		out.e = "colonists can't reach it"
	return out

## The tiles just outside one side of a footprint (0 north, 1 south, 2 west, 3 east), x wrapped.
func _side_tiles(x: int, y: int, s: Vector2i, side: int) -> Array:
	var out: Array = []
	match side:
		0, 1:
			var ty := y - 1 if side == 0 else y + s.y
			for i in s.x:
				out.append(Vector2i(posmod(x + i, Defs.WORLD_W), ty))
		_:
			var tx := posmod(x - 1 if side == 2 else x + s.x, Defs.WORLD_W)
			for j in s.y:
				out.append(Vector2i(tx, y + j))
	return out

## A free walkable tile beside the footprint: side `first` middle-out, then the other sides in order; (-1, -1) none.
func _port_land(x: int, y: int, s: Vector2i, first: int) -> Vector2i:
	for k in 4:
		var sd := first if k == 0 else (k - 1 if k - 1 < first else k)
		var st: Array = _side_tiles(x, y, s, sd)
		var mid := st.size() / 2
		for i in 2 * st.size():
			var j := mid + ((i + 1) / 2 if i % 2 == 1 else -(i / 2))
			if j < 0 or j >= st.size():
				continue
			var t: Vector2i = st[j]
			if t.y >= 0 and t.y < Defs.WORLD_H and world.passable(t.x, t.y):
				return t
	return Vector2i(-1, -1)

## True when a finished store (crate, storage, warehouse...) is within PORT_STORE_R tiles of a port's land tile: the
## port is stock-side (vessels load from and unload into colony stock); else it is an outpost with its own buffer.
func port_near_store(land: Vector2i) -> bool:
	if claim_op_at(land) > 0:
		return false                       # v0.2.3 outposts rule 6: a port in an own claim is outpost-side, store or not
	for b in buildings:
		if b.done and def(b.kind).has("store") and Defs.tile_dist(land, center(b)) <= PORT_STORE_R:
			return true
	return false

## Tiles from `tile` to the nearest finished store colonists can reach (not flagged unreachable); -1 = none. The
## storage_dist argument of Transport.haul_target (API.md 6). Only called while a port exists.
func store_dist(tile: Vector2i) -> int:
	var best := -1
	for b in buildings:
		if b.done and def(b.kind).has("store") and not _skip_unreachable(b):
			var dd := Defs.tile_dist(tile, center(b))
			if best < 0 or dd < best:
				best = dd
	return best

## The `migrants` sim event (API.md 5): n newcomers step off a ship at `tile` (the harbour's land tile), one new
## household, and walk home. Returns how many found a free tile within 6. v023-simfix: the last nc + ne of them are
## children and elders, aged by Families.migrant_age like a walking group (adults first, then children, then elders).
func ship_migrants(n: int, tile: Vector2i, nc: int = 0, ne: int = 0) -> int:
	nc = clampi(nc, 0, n)
	ne = clampi(ne, 0, n - nc)
	var na := n - nc - ne
	var placed := 0
	var first := 0
	for off: Vector2i in _rings(6):
		if placed >= n or population() >= Defs.POP_MAX:
			break
		var p := Vector2i(posmod(tile.x + off.x, Defs.WORLD_W), tile.y + off.y)
		if not world.passable(p.x, p.y):
			continue
		var a := _new_agent(p)
		if families != null and placed >= na:
			families.migrant_age(a, Families.CHILD if placed < na + nc else Families.ELDER, tick)
		a.task = {"k": "wander", "s": "go", "t": Defs.tkey(home.x, home.y)}
		agents.append(a)
		if cit_host != null:
			cit_host.added(a, first, true)
		if placed == 0:
			first = int(a.id)
		placed += 1
	note_away("came", placed)
	if placed > 0:
		_event("%s arrived by ship." % ("1 person" if placed == 1 else "%d people" % placed))
	return placed

## simfix3: true if no open ground joins the crate to the ground around a footprint at (x, y) (across a river or
## a mountain wall: both sides too big for `_enclosed`'s pocket flood). Before, such a site was placed, flagged
## unreachable and retried by colonists every UNREACH_RETRY_TICKS with a 6000-node path search (60-240 ms sim
## steps; the balance player's quarry on seeds 7 and 14). Pathfind's cached chunk components answer it in about
## a millisecond. Memoised with `_enclosed` (until the next building change).
func _cut_off(x: int, y: int, size: Vector2i) -> bool:
	if buildings.is_empty():
		return false
	var key := _cut_key(x, y, size)
	var e = _reach_memo.get(key)
	if e != null and _still(e, 2):
		if reach_verify and _cut_off_calc(x, y, size)[0] != e[0]:
			_verify_fail("_cut_off", Vector2i(x, y))
		return e[0]
	if e == null:
		reach_stats[2] += 1
	var got := _cut_off_calc(x, y, size)
	_reach_memo[key] = [got[0], _chg_base + _chg.size(), world.pass_ver, got[1], Rect2i(x - 1, y - 1, size.x + 2, size.y + 2)]
	return got[0]

static func _cut_key(x: int, y: int, size: Vector2i) -> int:
	return -(Defs.tkey(x, y) * 16 + size.x * 4 + size.y) - 1

## Is _cut_off's answer there and still good (it costs next to nothing to ask)?
func _cut_known(x: int, y: int, size: Vector2i) -> bool:
	var e = _reach_memo.get(_cut_key(x, y, size))
	return e != null and _still(e, 2)

## [cut off?, the region (tiles) Pathfind.connected floods for it (size 0: the answer reads no ground)].
func _cut_off_calc(x: int, y: int, size: Vector2i) -> Array:
	var start := Vector2i(-1, -1)
	for k in _ring_goals(buildings[0]):
		start = Defs.key_tile(k)
		break
	var result := false
	var reg := Rect2i()
	if start.x >= 0:
		var ring := _ring_goals({"x": x, "y": y, "w": size.x, "h": size.y})
		result = not ring.is_empty() and Pathfind.connected(world, start, ring, true) == 0
		if not ring.is_empty():
			reg = _region_tiles(start, ring.keys())
	return [result, reg]

## v0.2.1 Bug 14: may a colonist stand on p and walk to the crate? Open ground with a neighbour joined to the crate's
## ring (Pathfind.reach_area over the square of radius r round the crate's centre, via `_gather_reach`: memoised until
## a building or wall lands near it), so nobody lands or wanders across the river, behind watchtowers or into a
## pocket between buildings. No crate, or p outside the square: open ground counts (the old rule).
func crate_reach(p: Vector2i, r: int) -> bool:
	if not world.passable(p.x, p.y):
		return false
	if buildings.is_empty():
		return true
	var cr: Dictionary = buildings[0]
	var sz: Vector2i = def(cr.kind).size
	var n := 2 * r + 1
	var dx := posmod(p.x - (int(cr.x) + sz.x / 2) + r, Defs.WORLD_W)
	var dy := p.y - (int(cr.y) + sz.y / 2) + r
	if dx >= n or dy < 0 or dy >= n:
		return true
	return _gather_reach(String(cr.kind), int(cr.x), int(cr.y), r)[dy * n + dx] == 1

# --- Player actions (called by Sim._apply for commands) ------------------------------------

func place(kind: String, x: int, y: int) -> int:
	if placement_error(kind, x, y) != "":
		return 0
	return place_checked(kind, x, y)

## Citizens (CITIZENS_CONTRACT 7): place() for a site owned by household `owner` (0 = public). 0 = refused.
func place_for(kind: String, x: int, y: int, owner: int) -> int:
	var id := place(kind, x, y)
	if id > 0 and owner != 0:
		building(id)["own"] = owner
	return id

## place() for a caller that has just run placement_error itself (simfix4-spikes: Sim's place command checked every
## site twice in one tick, the second check 0.4-0.7 ms on the cloud runner after a building change).
## v0.2.4 wire: `lv` >= 0 places that level directly (Levels.place_as'd kind): its lot, C(L) and build work (doc 3.9).
func place_checked(kind: String, x: int, y: int, lv: int = -1) -> int:
	# simfix4-spikes: placement_error's _cut_off (memoised until this building is added) found the crate's open ground
	# joined to this site's ring: the crate -> site search below then skips Pathfind's component check (same answer;
	# the check only ends a search that can't succeed: 0.5-0.7 ms of the 3-5 ms place-command steps).
	var s: Vector2i = def(kind).size if lv < 0 else Levels.size(kind, lv)
	var cut = _reach_memo.get(-(Defs.tkey(x, y) * 16 + s.x * 4 + s.y) - 1)
	var joined: bool = cut != null and _still(cut, 2) and cut[0] == false
	var start0 := Vector2i(-1, -1)
	if joined and not buildings.is_empty():
		for k in _ring_goals(buildings[0]):
			start0 = Defs.key_tile(k)
			break
	var b := _new_building(kind, x, y)
	if lv >= 0:
		set_lv(b, lv)
		b.w = s.x
		b.h = s.y
		b.cost = Levels.cost(kind, lv).duplicate()
		b.bt = Levels.work(kind, lv)
	elif kind == Outp.KIND and outpost_cost_why() != "":
		b.cost = outpost_cost()              # stone-dry: the price it was started at stays its price
	for t in footprint(b):
		var p := Defs.key_tile(t)
		world.set_tile(p.x, p.y, T.DIRT)     # cleared ground: part of the world-change layer
		if reserved.has(t):
			_drop_task_on_tile(t)
	_add_building(b)
	ground.displace(self, footprint(b))    # lane hauling: piles under the new footprint move aside
	Industry.on_place(self, b)
	# QA-1: one real path search from the crate (placement only ruled out closed pockets). No
	# way there (across water): the site is placed but flagged unreachable and skipped.
	if buildings.size() > 1:
		var start := Vector2i(-1, -1)
		for k in _ring_goals(buildings[0]):
			start = Defs.key_tile(k)
			break
		var fw := _far_weight(start, center(b)) if op_count() > 0 else 1   # v0.2.3 outposts: a far site's bigger search
		if start.x >= 0 and Pathfind.find(world, start, _ring_goals(b), center(b), Pathfind.MAX_EXPAND * fw, false,
				not (joined and start == start0)) == null and not _sail_ok(b):
			b.unreach = tick + Defs.UNREACH_RETRY_TICKS
			_event("Colonists can't find a way to that %s." % String(def(kind).name).to_lower())
	return b.id

## Gatherable tiles (and ones regrowing into them) within a gatherer's radius if its top-left
## were at (x, y) that colonists can walk to from it (simfix4). Read-only (the UI may call it).
func gather_tiles(kind: String, x: int, y: int) -> int:
	return gather_count(kind, x, y, true)

## simfix4: the same count; `reachable_only` false counts every such tile in range, walkable or not.
## perf5: row runs straight from the chunk arrays and a per-kind table of the counted terrain (the same tiles as the
## ring loop over `world.tile` it replaces: the count doesn't depend on order; 0.45-0.7 ms a call on the cloud runner).
func gather_count(kind: String, x: int, y: int, reachable_only: bool) -> int:
	var d := def(kind)
	if not d.has("gather"):
		return 0
	var tab := _gather_tab(kind, true)
	var sz: Vector2i = d.size
	var cx := posmod(x + sz.x / 2, Defs.WORLD_W)
	var cy := y + sz.y / 2
	var r := int(d.radius)
	var w2 := 2 * r + 1
	var re := mini(r, RING_MAX)           # _rings covers at most RING_MAX
	var reach := _gather_reach(kind, x, y) if reachable_only else PackedByteArray()
	var n := 0
	var cs := Defs.CHUNK_SIZE
	for dy in range(-re, re + 1):
		var ty := cy + dy
		var ri := (dy + r) * w2 + r
		if ty < 0 or ty >= Defs.WORLD_H:
			if tab[T.ICE] == 1:            # (world.tile: ice off the map)
				for dx in range(-re, re + 1):
					if not reachable_only or reach[ri + dx] == 1:
						n += 1
			continue
		var row := (ty % cs) * cs
		var cyk := ty / cs
		var dx := -re
		while dx <= re:
			var wx := posmod(cx + dx, Defs.WORLD_W)
			var lx := wx % cs
			var run := mini(cs - lx, re - dx + 1)
			var ch: PackedByteArray = world.get_chunk(wx / cs, cyk)
			var i0 := row + lx
			if reachable_only:
				var rj := ri + dx
				for k in run:
					if tab[ch[i0 + k]] == 1 and reach[rj + k] == 1:
						n += 1
			else:
				for k in run:
					n += tab[ch[i0 + k]]
			dx += run
	return n

const RING_MAX := 20                  # _rings' widest square (its cache is 41 x 41)
static var _gtabs := {}               # perf5 (derived): "kind" / "kind+" -> PackedByteArray terrain id -> 1 if it counts

## perf5: terrain id -> 1 for a gatherer's goods (`regrow`: and tiles regrowing into them), as `types.has(t)` /
## `types.has(t) or types.has(REGROWS_INTO.get(t, -1))`.
static func _gather_tab(kind: String, regrow: bool) -> PackedByteArray:
	var key := kind + ("+" if regrow else "")
	var got = _gtabs.get(key)
	if got != null:
		return got
	var types: Array = Defs.bdef(kind).gather
	var tab := PackedByteArray()
	tab.resize(256)
	for t in 256:
		if types.has(t) or (regrow and types.has(REGROWS_INTO.get(t, -1))):
			tab[t] = 1
	_gtabs[key] = tab
	return tab

## simfix4: which tiles of a gatherer's range (top-left at (x, y)) colonists can work from ground joined to the
## building's ring: Pathfind.reach_area over the (2r+1)^2 square round its centre (row-major, 1 = yes). Before, the
## range counted rock across a river (seed 11's quarry at (654, 5591) had only that), placement allowed it, and each
## worker re-ran a failing path search for every such tile each SKIP_TICKS (193 failed searches, 27 ms steps).
## Memoised in `_reach_memo` per world.pass_ver (terrain edits that change passability: none in play today, every
## Colony set_tile turns open ground into open ground; tests and future bridges/terraforming do) until a building
## change can move the answer (`_still`).
func _gather_reach(kind: String, x: int, y: int, radius: int = -1) -> PackedByteArray:
	var d := def(kind)
	var r := int(d.radius) if radius < 0 else radius
	var sz: Vector2i = d.size
	var xm := posmod(x, Defs.WORLD_W)
	var key := Vector4i(xm, y, r * 64 + sz.x * 8 + sz.y, world.pass_ver)
	var e = _reach_memo.get(key)
	var redo := false
	if e != null:
		if _still(e, 0):
			if reach_verify:
				var st: Array = []
				for k in _ring_goals({"x": xm, "y": y, "w": sz.x, "h": sz.y}):
					st.append(Defs.key_tile(k))
				var c0 := Vector2i(posmod(xm + sz.x / 2, Defs.WORLD_W), y + sz.y / 2)
				var fresh := PackedByteArray()
				if st.is_empty():
					fresh.resize((2 * r + 1) * (2 * r + 1))
				else:
					fresh = Pathfind.reach_area(world, st, Rect2i(c0.x - r, c0.y - r, 2 * r + 1, 2 * r + 1))
				if fresh != e[0]:
					_verify_fail("_gather_reach", Vector2i(xm, y))
			return e[0]
		redo = true                  # a change inside its region: the stamp below would differ too
	else:
		reach_stats[2] += 1
	if _reach_memo.size() > 4096:
		_reach_memo.clear()
	var starts: Array = []
	for k in _ring_goals({"x": xm, "y": y, "w": sz.x, "h": sz.y}):
		starts.append(Defs.key_tile(k))
	var c := Vector2i(posmod(xm + sz.x / 2, Defs.WORLD_W), y + sz.y / 2)
	var rect := Rect2i(c.x - r, c.y - r, 2 * r + 1, 2 * r + 1)
	var out := PackedByteArray()
	var reg := Rect2i()
	if starts.is_empty():
		out.resize((2 * r + 1) * (2 * r + 1))      # boxed in: nothing is workable
	else:
		reg = _region_tiles(starts[0], [Vector2i(rect.position.x - 1, rect.position.y - 1), Vector2i(rect.end.x, rect.end.y),
			Vector2i(rect.position.x - 1, rect.end.y), Vector2i(rect.end.x, rect.position.y - 1)] + starts)
		# A building change elsewhere leaves this range's chunks as they were: same stamp, same answer.
		# (After a change inside its region, `redo`, the stamp would differ: straight to the flood.)
		if redo:
			_reach_area_memo.erase(key)
			out = Pathfind.reach_area(world, starts, rect)
		else:
			var sig := Pathfind.area_sig(world, starts, rect)
			var old = _reach_area_memo.get(key)
			if old != null and old[0] == sig and old[1] == starts:
				out = old[2]
			else:
				out = Pathfind.reach_area(world, starts, rect)
				if _reach_area_memo.size() > 1024:
					_reach_area_memo.clear()
				_reach_area_memo[key] = [sig, starts, out]
	# [answer, change no., pass_ver, region (tiles), the building and its ring, the range, volatile]
	_reach_memo[key] = [out, _chg_base + _chg.size(), world.pass_ver, reg, Rect2i(xm - 1, y - 1, sz.x + 2, sz.y + 2), rect,
		rect.position.y < 1]
	return out

## simfix4: a mark of the buildings standing (= of passability) for "until the world changes" memories, from saved
## state only, so a loaded game remembers the same. Every placement brings a new last id (ids only grow) and every
## removal lowers the count; both back to an earlier mark only when the same buildings stand again.
func world_mark() -> int:
	return (int(buildings.back().id) * 4096 + buildings.size()) if not buildings.is_empty() else 0

## QA-1: true if the ground around a footprint at (x, y) is a closed pocket (fewer than
## REACH_FLOOD_TILES tiles, 4-way flood, which equals the pathfinder's 8-way without corner
## cutting) that doesn't touch the crate. Open ground is assumed reachable here; place() runs
## the real path search. Memoised until a building change touches the ground it read (`_still`), so the ghost can
## ask every frame.
func _enclosed(x: int, y: int, size: Vector2i) -> bool:
	var key := Defs.tkey(x, y) * 16 + size.x * 4 + size.y
	var e = _reach_memo.get(key)
	if e != null and _still(e, 1):
		if reach_verify and _enclosed_calc(x, y, size)[0] != e[0]:
			_verify_fail("_enclosed", Vector2i(x, y))
		return e[0]
	if e == null:
		reach_stats[2] += 1
	if _reach_memo.size() > 4096:
		_reach_memo.clear()
	var got := _enclosed_calc(x, y, size)
	if reach_verify and _enclosed_calc_ref(x, y, size) != got:
		_verify_fail("_enclosed_calc", Vector2i(x, y))
	_reach_memo[key] = [got[0], _chg_base + _chg.size(), world.pass_ver, got[1]]
	return got[0]

## [enclosed?, the box of every tile whose passability it read (x from `x`, may run past the seam)].
## Lane cit-perf: the same flood (same start order, same neighbour order, same stops, so the same answer and the same
## box) on a byte grid of the ground within ENC_WIN tiles of the footprint: terrain read as row runs
## (`_tile_rect`), seen / footprint / crate-ring / passability kept as bits, the queue as grid indices (no
## dictionaries or Vector2i lists); tiles on the grid's frame or past it fall back to the old per-tile reads. A child's play-spot check or a placement flood cost
## 0.2-0.3 ms each on the cloud runner, 3-4 of them at dawn. `_enclosed_calc_ref` is the old code (reach_verify).
func _enclosed_calc(x: int, y: int, size: Vector2i) -> Array:
	var m := ENC_WIN
	var ww := size.x + 2 * m
	var wh := size.y + 2 * m
	var terr := _tile_rect(x - m, y - m, ww, wh)
	# per grid tile: 1 seen or footprint, 2 crate ring, 4 passability known, 8 passable, 16 the grid's frame (tiles on
	# it or past it go the slow way: coordinates, `far`, world.passable)
	var st := PackedByteArray()
	st.resize(ww * wh)
	var last := (wh - 1) * ww
	for gx in ww:
		st[gx] = 16
		st[last + gx] = 16
	for gy in wh:
		st[gy * ww] = 16
		st[gy * ww + ww - 1] = 16
	for oy in size.y:
		for ox in size.x:
			st[(oy + m) * ww + ox + m] = 1
	var near_crate := {}
	if not buildings.is_empty():
		near_crate = _ring_goals(buildings[0])
		for k: int in near_crate:
			var kt := Defs.key_tile(k)
			var gx := Defs.wrap_dx(kt.x, x) + m
			var gy := kt.y - y + m
			if gx >= 0 and gx < ww and gy >= 0 and gy < wh:
				st[gy * ww + gx] |= 2
	var w := Defs.WORLD_W
	var colx := PackedInt32Array()     # grid column -> wrapped world x
	colx.resize(ww)
	for gx in ww:
		colx[gx] = posmod(x - m + gx, w)
	var row0 := (y - m) * w            # tile key of grid row gy = row0 + gy * w + colx[gx]
	var blocked: Dictionary = world.blocked
	var pass_tab := _pass_tab()
	var offs := PackedInt32Array([1, -1, ww, -ww])   # +x, -x, +y, -y (the flood's neighbour order)
	var far := {}                      # tile key -> true: seen tiles on or past the frame
	var fx := PackedInt32Array()       # their x (relative to `x`, unwrapped) and y (relative to `y`)
	var fy := PackedInt32Array()
	var q := PackedInt32Array()        # the flood queue: grid index (>= 0) or -1 - index into fx / fy
	for oy in range(-1, size.y + 1):
		for ox in range(-1, size.x + 1):
			var j := (oy + m) * ww + ox + m
			var b := st[j]
			if b & 1:
				continue
			if not (b & 4):
				b |= 4
				if pass_tab[terr[j]] == 1 and not blocked.has(row0 + (oy + m) * w + colx[ox + m]):
					b |= 8
				st[j] = b
			if b & 8:
				st[j] = b | 1
				q.append(j)
	var seen_n := q.size()
	var i := 0
	var result := true
	var x0 := -1                      # read box, x relative to `x`
	var x1 := size.x
	var y0 := -1                      # (y relative here; absolute in the box)
	var y1 := size.y
	while i < q.size():
		var e := q[i]
		i += 1
		var rx: int
		var ry: int
		var goal: bool
		if e >= 0:
			ry = e / ww
			rx = e - ry * ww - m
			ry -= m
			goal = (st[e] & 2) != 0
		else:
			rx = fx[-1 - e]
			ry = fy[-1 - e]
			var gx0 := rx + m
			var gy0 := ry + m
			if gx0 >= 0 and gx0 < ww and gy0 >= 0 and gy0 < wh:
				goal = (st[gy0 * ww + gx0] & 2) != 0
			else:
				goal = near_crate.has((y + ry) * w + posmod(x + rx, w))
		if goal or seen_n >= Defs.REACH_FLOOD_TILES:
			result = false
			break
		x0 = mini(x0, rx - 1)
		x1 = maxi(x1, rx + 1)
		y0 = mini(y0, ry - 1)
		y1 = maxi(y1, ry + 1)
		for d in 4:
			var n := -1
			if e >= 0:
				n = e + offs[d]
				if st[n] & 16:
					n = -1
			else:
				var gx: int = rx + _N4X[d] + m
				var gy: int = ry + _N4Y[d] + m
				if gx >= 1 and gx < ww - 1 and gy >= 1 and gy < wh - 1:
					n = gy * ww + gx
			if n >= 0:
				var b := st[n]
				if b & 1:
					continue
				if not (b & 4):
					b |= 4
					var gy2 := n / ww
					if pass_tab[terr[n]] == 1 and not blocked.has(row0 + gy2 * w + colx[n - gy2 * ww]):
						b |= 8
					st[n] = b
				if not (b & 8):
					continue
				st[n] = b | 1
				q.append(n)
			else:
				var nx: int = rx + _N4X[d]
				var ny: int = ry + _N4Y[d]
				var k := Defs.tkey(x + nx, y + ny)
				if far.has(k) or not world.passable(x + nx, y + ny):
					continue
				far[k] = true
				fx.append(nx)
				fy.append(ny)
				q.append(-fx.size())
			seen_n += 1
	return [result, Rect2i(x + x0, y + y0, x1 - x0 + 1, y1 - y0 + 1)]

## The flood as QA-1 / perf5 wrote it: reach_verify's reference for `_enclosed_calc` (answer and box).
func _enclosed_calc_ref(x: int, y: int, size: Vector2i) -> Array:
	var foot := {}
	for oy in size.y:
		for ox in size.x:
			foot[Defs.tkey(x + ox, y + oy)] = true
	var near_crate := {}
	if not buildings.is_empty():
		near_crate = _ring_goals(buildings[0])
	var seen := {}
	var open: Array = []
	for oy in range(-1, size.y + 1):
		for ox in range(-1, size.x + 1):
			var k := Defs.tkey(x + ox, y + oy)
			if not foot.has(k) and not seen.has(k) and world.passable(x + ox, y + oy):
				seen[k] = true
				open.append(Vector2i(posmod(x + ox, Defs.WORLD_W), y + oy))
	var i := 0
	var result := true
	var x0 := -1                      # read box, x relative to `x`
	var x1 := size.x
	var y0 := y - 1
	var y1 := y + size.y
	while i < open.size():
		var q: Vector2i = open[i]
		i += 1
		if near_crate.has(Defs.tkey(q.x, q.y)) or seen.size() >= Defs.REACH_FLOOD_TILES:
			result = false
			break
		var qx := Defs.wrap_dx(q.x, x)
		x0 = mini(x0, qx - 1)
		x1 = maxi(x1, qx + 1)
		y0 = mini(y0, q.y - 1)
		y1 = maxi(y1, q.y + 1)
		for dd: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var nx: int = q.x + dd.x
			var ny: int = q.y + dd.y
			var k := Defs.tkey(nx, ny)
			if not seen.has(k) and not foot.has(k) and world.passable(nx, ny):
				seen[k] = true
				open.append(Vector2i(posmod(nx, Defs.WORLD_W), ny))
	return [result, Rect2i(x + x0, y0, x1 - x0 + 1, y1 - y0 + 1)]

## perf5: whether memo entry `e` ([answer, change no., pass_ver, ...]; `kind` 0 _gather_reach, 1 _enclosed,
## 2 _cut_off) still holds after the building changes logged since it was made or last checked. A change keeps it
## only when it provably can't move the answer:
## - it lies outside the ground the answer read (_enclosed: the box of tiles its flood looked at; _gather_reach and
##   _cut_off: Pathfind's flood region, `_region_tiles`; nothing outside it is ever read), and doesn't touch the
##   crate's ring (_enclosed, _cut_off: the flood's goal / start) or the asking footprint's ring (the starts/goals);
## - or (_gather_reach, _cut_off) it lies inside the region with its whole ring of 8-neighbours open just after the
##   change and inside the region too (`local`). Then the footprint plus ring is one open 4-connected patch before
##   (placed) or after (removed) the change, so it is all joined to the starts or none of it is, and any way through
##   the footprint goes round the ring instead: the ground joined to the starts only loses (placed) or gains
##   (removed) the footprint's own tiles. So _cut_off's goals (off the footprint) are joined exactly as before, and
##   _gather_reach's "a neighbour is joined" moves only on footprint tiles with all 8 neighbours inside the
##   footprint: placed, they become 0 (patched here); removed, the entry is recomputed.
## Terrain passability edits (world.pass_ver) since the entry: recomputed at the next building change, as when every
## building change cleared the memo. Patches `e` in place and stamps it with the current change number.
## MP-CORE: the log is the world's (every colony's changes). An entry's crate flag (c[6]) is the logging colony's;
## for another colony's entry (c[7] != pid) the crate ring is this colony's, judged now (`_crate_hit`): the same
## answer as judging it when it was logged, because a change of this colony's crate after the entry's stamp is itself
## a logged crate change that fails kinds 1 and 2 anyway, and kind 0 never reads the flag.
func _still(e: Array, kind: int) -> bool:
	var chg: Array = _chg            # the colony's own mirrors (see `_chg` above): the world's log, read fast
	var base: int = _chg_base
	var now := base + chg.size()
	var seq: int = e[1]
	if seq == now:
		return true
	if seq < base or int(e[2]) != world.pass_ver or (kind == 0 and e[6]):
		reach_stats[1] += 1
		return false
	for j in range(seq - base, chg.size()):
		var c: Array = chg[j]
		var fx: int = c[0]
		var fy: int = c[1]
		var fw: int = c[2]
		var fh: int = c[3]
		if kind == 1:
			if (c[6] if c[7] == pid else _crate_hit(fx, fy, fw, fh)) or _hits(e[3], fx, fy, fw, fh):
				reach_stats[1] += 1
				return false
			continue
		var own: Rect2i = e[4]
		if (kind == 2 and (c[6] if c[7] == pid else _crate_hit(fx, fy, fw, fh))) or _hits(own, fx, fy, fw, fh):
			reach_stats[1] += 1
			return false
		var reg: Rect2i = e[3]
		if reg.size.x == 0 or not _hits(reg, fx, fy, fw, fh):
			continue
		if not c[5] or not _inside(reg, fx - 1, fy - 1, fw + 2, fh + 2):
			reach_stats[1] += 1
			return false
		if kind == 0 and fw > 2 and fh > 2:
			var rect: Rect2i = e[5]
			var out: PackedByteArray = e[0]
			var w2 := rect.size.x
			var hit := false
			for ty in range(maxi(fy + 1, rect.position.y), mini(fy + fh - 1, rect.end.y)):
				for tx in range(fx + 1, fx + fw - 1):
					var rx := posmod(tx - rect.position.x, Defs.WORLD_W)
					if rx < w2:
						if not c[4]:
							reach_stats[1] += 1
							return false
						out[(ty - rect.position.y) * w2 + rx] = 0
						hit = true
			if hit:
				e[0] = out
				reach_stats[4] += 1
	e[1] = now
	reach_stats[0] += 1
	return true

## perf5: logs a building change for `_still` (b just added, `added`, or just removed). `open`: its footprint tiles
## were open just before it went down (added) / are open now (removed). `crate0`: buildings[0] before the change.
## MP-CORE: into the world's log (one colony: today's numbers and trim exactly), tagged with this colony's pid.
func _note_change(b: Dictionary, added: bool, open: bool, crate0) -> void:
	var x: int = b.x
	var y: int = b.y
	var w: int = b.w
	var h: int = b.h
	var local := open
	if local:
		for oy in range(-1, h + 1):
			for ox in range(-1, w + 1):
				if (ox < 0 or ox >= w or oy < 0 or oy >= h) and not world.passable(x + ox, y + oy):
					local = false
	var crate1 = buildings[0] if not buildings.is_empty() else null
	var crate := not is_same(crate0, crate1)
	if not crate and crate1 != null:
		crate = _hits(Rect2i(int(crate1.x) - 1, int(crate1.y) - 1, int(crate1.w) + 2, int(crate1.h) + 2), x, y, w, h)
	_chg.append([posmod(x, Defs.WORLD_W), y, w, h, added, local, crate, pid])
	var n := _chg.size()
	if n > 256:   # the same contents as world.chg.slice(128), in place (every colony's `_chg` is this object)
		for i in range(128, n):
			_chg[i - 128] = _chg[i]
		_chg.resize(n - 128)
		_set_chg_base(_chg_base + 128)

## MP-CORE: true if footprint (x, y, w, h) (x on the map) touches this colony's crate ring (the flood goal / start of
## `_enclosed` and `_cut_off`): `_note_change`'s crate test, for a change another colony logged.
func _crate_hit(x: int, y: int, w: int, h: int) -> bool:
	if buildings.is_empty():
		return false
	var k: Dictionary = buildings[0]
	return _hits(Rect2i(int(k.x) - 1, int(k.y) - 1, int(k.w) + 2, int(k.h) + 2), x, y, w, h)

## perf5: true if footprint (x, y, w, h) (x on the map) overlaps `r` (tiles; r's x may run past the seam).
static func _hits(r: Rect2i, x: int, y: int, w: int, h: int) -> bool:
	if r.size.x <= 0 or y + h <= r.position.y or y >= r.end.y:
		return false
	var fx := r.position.x + posmod(x - r.position.x, Defs.WORLD_W)   # the copy of x at or right of r's left edge
	return fx < r.end.x or fx - Defs.WORLD_W + w > r.position.x

## perf5: true if box (x, y, w, h) lies wholly inside `r` (same frames as `_hits`).
static func _inside(r: Rect2i, x: int, y: int, w: int, h: int) -> bool:
	if y < r.position.y or y + h > r.end.y:
		return false
	var fx := r.position.x + posmod(x - r.position.x, Defs.WORLD_W)
	return fx + w <= r.end.x

## perf5: the tiles Pathfind floods for a request from `s0` that must cover `pts` (its `_region`: the blocks of s0
## and pts plus REGION_MARGIN blocks all round), x from s0's block (may run past the seam); size 0 when wider or
## taller than REGION_MAX blocks (Pathfind then reads no ground). Same arithmetic as Pathfind._region over
## Defs.tkey/key_tile of the points (`pts`: Vector2i or tile keys).
static func _region_tiles(s0: Vector2i, pts: Array) -> Rect2i:
	var bk: int = Pathfind.BLOCK
	var nb := Defs.WORLD_W / bk
	var sbx := posmod(s0.x, Defs.WORLD_W) / bk
	var sby := floori(float(s0.y) / bk)
	var x0 := 0
	var x1 := 0
	var y0 := 0
	var y1 := 0
	for p in pts:
		var t: Vector2i = Defs.key_tile(p) if p is int else Defs.key_tile(Defs.tkey(p.x, p.y))
		var dbx := wrapi(t.x / bk - sbx + nb / 2, 0, nb) - nb / 2
		var dby: int = floori(float(t.y) / bk) - sby
		x0 = mini(x0, dbx)
		x1 = maxi(x1, dbx)
		y0 = mini(y0, dby)
		y1 = maxi(y1, dby)
	x0 -= Pathfind.REGION_MARGIN
	y0 -= Pathfind.REGION_MARGIN
	x1 += Pathfind.REGION_MARGIN
	y1 += Pathfind.REGION_MARGIN
	if x1 - x0 + 1 > Pathfind.REGION_MAX or y1 - y0 + 1 > Pathfind.REGION_MAX:
		return Rect2i()
	return Rect2i((sbx + x0) * bk, (sby + y0) * bk, (x1 - x0 + 1) * bk, (y1 - y0 + 1) * bk)

## perf5 (reach_verify): a kept answer differed from a fresh one.
func _verify_fail(what: String, at: Vector2i) -> void:
	reach_stats[3] += 1
	push_error("perf5 reach memo: %s at %s kept a stale answer (tick %d)" % [what, at, tick])

## Lane v021-simfollow: a family's private building is theirs. With citizens' wage jobs on, a building (or site)
## whose owner household is still alive can't be cancelled or removed by the government, through any command path
## (UI, helper, script, a multiplayer peer). The same rule as ColonyHud.family_keeps / OwnershipView.code(sim, b) > 0,
## read from this colony's sim state only (integer own id + Households.alive/crest arrays: identical on every peer).
## Jobs off (or citizens off): always false, so those games are untouched.
const FAMILY_KEEPS_REASON := "a family owns it"
func family_keeps(b) -> bool:
	if b == null or cit == null or not bool(cit.jobs_on) or cit.jobs == null or cit.sk == null:
		return false
	var own := int(b.get("own", 0))
	return own > 0 and cit.hh.is_alive(own) and int(cit.hh.crest[own]) > 0

## Lane fix-1222: the same for a company: a building it paid for (or took over: "eo") is its own while the company is
## there. Once it closed ("ab") the state may clear it away, for the goods inside and no share of the building cost.
## ("eo" 0 is the state itself: a public work it ordered and paid for is removed as any public building.)
const COMPANY_KEEPS_REASON := Levels.COMPANY_OWNS
static func company_keeps(b) -> bool:
	return b != null and int(b.get("eo", 0)) > 0 and not b.has("ab")

## rel-fix-net 4: a hero stands where the economy's building on `cell` is about to grow (its expansion is done), or on
## the empty 3x3 lot of a new one: it waits for him (construction.gd asks every hour, entry.gd at its next look).
func lot_waits(cell: int) -> bool:
	if cell < 0 or port_host == null or not port_host.has_method("hero_block"):
		return false
	var b = econ_building_at(cell)
	if b != null:
		return b.has("eup") and Levels.hero_in_way(self, b, int(b.eup))
	var p := Defs.key_tile(cell)
	return port_host.hero_block(p.x, p.y, Vector2i(3, 3)) != ""

## Cancels a construction site: everything delivered or on its way comes back to the stockpile, a family's goods into
## its own claim (lane store-fix; what does not fit pays what it owes the town store first).
## Refused (false) for a site a living family owns with jobs on (family_keeps), or a company (company_keeps).
func cancel(id: int) -> bool:
	var b = building(id)
	if b == null or b.done:
		return false
	if family_keeps(b):
		_event("Can't cancel that: %s." % FAMILY_KEEPS_REASON)
		return false
	if company_keeps(b):
		_event("Can't cancel that: %s." % COMPANY_KEEPS_REASON)
		return false
	var oe: String = Outp.removal_error(self, b)   # v0.2.3 outposts rule 8: not while buildings stand in its claim
	if oe != "":
		_event("Can't cancel that: %s." % oe)
		return false
	_release_all_for(id)
	var lost := 0
	var own: int = int(b.get("own", 0))
	var back = null                               # whose goods they are, as a load that comes back (no levy)
	if cit != null and own > 0 and not cit.chartered and cit.hh.is_alive(own):
		back = {"co": own, "cl": 1}
	for r in Defs.RES_COUNT:
		var put := deposit(r, b.delivered[r], back)      # QA-1: never over capacity; the rest is lost
		lost += b.delivered[r] - put
		if back != null:
			cit.site_lost(own, r, b.delivered[r] - put)
	if b.has("was") and Bridges.cancel_upgrade(self, b):   # v0.2.2: a cancelled upgrade leaves the old bridge
		if lost > 0:
			_event("Upgrade cancelled: %d goods lost (storage full)." % lost)
		return true
	_works_dropped(b)
	_remove_building(b)
	if lost > 0:
		_event("Construction cancelled: %d goods lost (storage full)." % lost)
	return true

## Every colonist working on, hauling for/from, or sheltering in building `id` drops it. Goods
## carried TO it go straight back into the stockpile (totals conserved, like a cancel).
func _release_all_for(id: int) -> void:
	for a in agents:
		var t: Dictionary = a.task
		if t.is_empty():
			continue
		if int(t.get("b", 0)) == id or int(t.get("to", 0)) == id or int(t.get("from", 0)) == id \
				or int(t.get("dest", 0)) == id:
			var carried_for_it: bool = t.k == "haul" and int(t.get("to", 0)) == id and t.s == "dst"
			_release(a)
			a.wait = 0
			if carried_for_it and a.carry >= 0:
				var put := deposit(a.carry, a.amt, a)   # what fits; the rest stays in hand (hauled later)
				a.amt -= put
				if a.amt <= 0:
					a.carry = -1
					a.amt = 0

## Deconstruct (stage 2): a site is cancelled (full refund of what was delivered); a finished
## building is removed and DECONSTRUCT_REFUND_PCT of its cost plus the goods in its buffers go
## back into storage, as much as fits (the rest is lost; the event says so); a closed company's building gives only the
## goods in it. Penned sheep go back to the wild. The crate can't be removed, nor a storage building whose capacity is
## holding goods. Returns "" or the reason it was refused.
func deconstruct(id: int) -> String:
	var b = building(id)
	if b == null:
		return "no such building"
	if b.kind == "crate":
		return "the supply crate can't be removed"
	if Charter.locked_in(self, b):
		return Charter.LOCKED_REASON   # lane charter2: the chartered Town Hall stays
	if family_keeps(b):
		return FAMILY_KEEPS_REASON     # lane v021-simfollow: a living family's building or site is theirs (jobs on)
	if company_keeps(b):
		return COMPANY_KEEPS_REASON
	var oe: String = Outp.removal_error(self, b)   # v0.2.3 outposts rule 8: not while buildings stand in its claim
	if oe != "":
		return oe
	if not b.done:
		cancel(id)
		_event("Construction cancelled: materials returned.")
		return ""
	# QA-2: housing with colonists in it at night (or in a storm) stays: removing it put six
	# colonists out into the cold, all downed within 2 min.
	if is_housing_kind(b.kind) and (night_call or cold_now):
		var inside := _slots_used(id)
		if inside > 0:
			return "%d colonist%s sheltering in it; wait for daylight" % [inside, " is" if inside == 1 else "s are"]
	# Lane fix-1222: its real room (a level 4 depot holds far more than its kind's first size). Homes: as before, no test.
	var store := capacity_of(b) if Levels.family(b.kind) == "storage" or _store_of(b.kind) > 0 else 0
	if store > 0 and stock_total() + storage_incoming > capacity() - store:
		return "the goods inside wouldn't fit anywhere else"
	if b.has("up"):
		Levels.cancel_upgrade(self, b)   # v0.2.4 LV-B: the step's goods go back first, then the old lot comes down
	_release_all_for(id)
	var back := Defs.zeros()
	var cost: Array = Levels.cost_of(b)   # level-nums: what was paid up to its own level
	var pct: int = 0 if int(b.get("eo", 0)) > 0 else Defs.DECONSTRUCT_REFUND_PCT   # (a closed company's: the state never paid for it)
	for r in Defs.RES_COUNT:
		back[r] = int(cost[r]) * pct / 100 + b.out[r] + b.inp[r]
	Pad.add_salvage(self, b, back)   # SPACE pad: fuel in the tank of a rocket standing on it
	if b.kind == "ranch":
		_free_sheep(b, int(b.get("herd", 0)))
	_works_dropped(b)
	_remove_building(b)
	var got := 0
	var lost := 0
	for r in Defs.RES_COUNT:
		var put := deposit(r, back[r])
		got += put
		lost += back[r] - put
	_event("%s removed: %d goods back in storage%s." % [Levels.name_of(b), got,
		"" if lost == 0 else " (%d lost: storage full)" % lost])
	return ""

func set_workers(id: int, n: int) -> void:
	var b = building(id)
	if b == null or not b.done or (cit_host != null and int(b.get("own", 0)) != 0) or b.has("eo"):
		return                   # citizens: a family's building is staffed by the family; LV-C: a firm's by the economy
	var want := 0 if b.has("held") else clampi(n, 0, Levels.crew_max(b))   # war-l5: nobody works at an outpost a civ holds; LV-B2: a level's workers
	while b.workers < want:
		var pick = null
		for a in agents:
			if a.b == 0 and Families.can_work(a) and (cit_host == null or cit_host.may_staff(a, b)):   # lane families: children don't take jobs; citizens: crew at public buildings only
				pick = a
				break
		if pick == null:
			break
		_release(pick)
		pick.b = id
		b.workers += 1
	while b.workers > want:
		# Lane crew-work: the newest worker goes, but never one Owen put here (cit_post) while another is left;
		# only pinned ones left (Owen's own - on the building): the newest goes and is back on auto.
		var drop := -1
		for i in range(agents.size() - 1, -1, -1):
			if agents[i].b == id:
				if drop < 0:
					drop = i
				if cit_host == null or not cit_host.pinned(agents[i]):
					drop = i
					break
		if drop < 0:
			break
		var a: Dictionary = agents[drop]
		if cit_host != null:
			cit_host.unpin(int(a.id))
		_release(a)
		a.b = 0
		b.workers -= 1

func complete(b: Dictionary) -> void:
	b.done = true
	if not Defs.is_army_piece(b.kind): note_away("built")
	_bld_epoch += 1            # fs-perf-2: _refuge's housing list rebuilds
	_bld_changed()
	b.progress = Defs.build_of(b) * 100
	if b.has("ax"):
		Bridges.on_complete(self, b)   # v0.2.2: the deck opens
	if b.kind == "farm":
		refield(b, false)
	if b.kind == Outp.KIND:
		Outp.on_change(self, b)   # v0.2.3 outposts: the claim is now a finished one
		_op_reset()               # v0.2.3 outposts (lane out-colony)
	if port_host != null:   # v0.2.3 transport (API.md 2): a finished dock / harbour / airport is a port
		if Defs.is_transport_kind(b.kind):
			port_host.port_built(self, b)
		elif port_host.transport != null and def(b.kind).has("store"):
			port_host.ports_restock(self)   # a store nearby turns an outpost port stock-side
	if cit != null:
		cit.on_building_done(b.id)

## Bench/tests: finish a site instantly as if fully supplied and built.
func debug_complete(id: int) -> void:
	var b = building(id)
	if b == null or b.done:
		return
	for a in agents:
		if int(a.task.get("b", 0)) == id or int(a.task.get("to", 0)) == id:
			_release(a)
	b.delivered = Defs.cost_of(b).duplicate()
	complete(b)

## rel-fix: a building of the economy leaves the map (fire, a siege, the player clearing an empty one). Its company hears
## of it at the start of the next hour of the economy; the word waits in the saved shocks. The economy's own pulling down
## (econ_demolish) finds no lot here: it let go of it first.
func _econ_gone(b: Dictionary) -> void:
	for cell in econ.firms.lots_of(int(b.eo), b.has("ab")):
		if is_same(econ_building_at(cell), b):
			econ.push_shock(Econ.DE.SHOCK_GONE, cell, 0, 0,
				Econ.DE.Cause.FIRE if int(b.get("fire", 0)) > 0 else Econ.DE.Cause.RAID)

func _remove_building(b: Dictionary) -> void:
	var crate0 = buildings[0] if not buildings.is_empty() else null
	if b.has("ax"):
		Bridges.on_remove(self, b)     # v0.2.2: the deck goes back to water; anyone on it steps off
	if b.has("eo") and econ != null:
		_econ_gone(b)              # rel-fix: before its lot is cleared
	for t in footprint(b):
		world.blocked.erase(t)
	for a in agents:
		if a.b == b.id:
			a.b = 0
		if a.sh == b.id:
			a.sh = 0
			a.inside = false
	buildings.erase(b)
	_by_id.erase(b.id)
	_upg.erase(int(b.id))      # v0.2.4 LV-B: burned or pulled down mid-upgrade (its step goods are gone with it)
	if b.kind == Outp.KIND:
		Outp.on_removed(self, b)   # v0.2.3 outposts: the claim goes (its store's goods are lost)
		CrewSail.on_outpost_gone(self, b)   # rc-review-sail 2: crews bound for / on its island get home
		_op_reset()                # v0.2.3 outposts (lane out-colony)
	if port_host != null and port_host.transport != null:   # v0.2.3 transport (API.md 2): the port goes with it
		if Defs.is_transport_kind(b.kind):
			port_host.transport.remove_port(port_host, int(b.id))
		elif b.done and def(b.kind).has("store"):
			port_host.ports_restock(self)
	_beds_tick = -1
	_bld_epoch += 1            # fs-perf-2: _refuge's housing list rebuilds
	_bld_changed()
	var now_open := true
	for t in footprint(b):
		var p := Defs.key_tile(t)
		if not world.passable(p.x, p.y):
			now_open = false
	_note_change(b, false, now_open, crate0)
	ground.disown(b.id)        # lane hauling: its piles stay for anyone to carry
	if cit != null:
		cit.on_building_removed(b.id)
	_rock_again(b)

# --- Tick ---------------------------------------------------------------------------

func step(now: int) -> void:
	tick = now
	_dk = world.decks
	_paths_left = PATHS_PER_TICK
	_out_left = 1
	_cap_hold = -1
	var t0 := 0
	if prof_on:
		t0 = Time.get_ticks_usec()
		prof[0] = 0
		prof[1] = 0
	if now % 30 == 0:
		_tick_regrow()
		_tick_health()
		_tick_ranches()
		_tick_growth()
		if prof_on:
			prof[0] = Time.get_ticks_usec() - t0
		_tick_s3()
		if prof_on:
			prof[1] = Time.get_ticks_usec() - t0 - prof[0]
	elif not rock.is_empty() and rock.has("look"):
		_tick_look()                         # stone-dry: never on the second's own busy tick
	elif not ways.is_empty():
		_tick_way()
	_tick_food()
	var t1 := Time.get_ticks_usec() if prof_on else 0
	_idle_left = IDLE_THINKS_PER_TICK
	_ss_memo = -1              # lane v021-nostore: a store site may have come or gone
	_cap_live = true
	for a in agents:
		_tick_agent(a)
	_cap_live = false
	_ss_memo = -1              # lane v021-nostore: a store site may have come or gone
	_idle_left = -1
	if prof_on:
		prof[2] = Time.get_ticks_usec() - t1
		prof[3] = Time.get_ticks_usec() - t0

func _tick_food() -> void:
	if agents.is_empty():
		return
	eat_timer -= 1
	if eat_timer > 0:
		return
	eat_timer = maxi(1, Defs.EAT_INTERVAL * 100 / (families.eat_weight(self) if families != null else agents.size() * 100))   # lane families: children eat less
	if cit_host != null:
		cit_host.eat()            # citizens: one person eats through the ledger (own food, else rations by law)
		return
	if meal_credit > 0:
		meal_credit -= 1          # the rest of a loaf / a cut of meat
		hunger = maxi(0, hunger - 1)
		return
	for r in Defs.FOOD_EAT_ORDER:
		if stock[r] - stock_reserved[r] > 0:
			stock[r] -= 1
			meal_credit = int(Defs.MEAL_VALUE[r]) - 1
			hunger = maxi(0, hunger - 1)
			return
	# QA-1: nothing in storage (it may be full of other goods): eat from a basket instead, the
	# forager's, farm's or ranch's output buffer (unreserved goods only).
	for b in buildings:
		if not b.done:
			continue
		for r in Defs.FOOD_EAT_ORDER:
			if b.out[r] - b.out_res[r] > 0:
				b.out[r] -= 1
				meal_credit = int(Defs.MEAL_VALUE[r]) - 1
				hunger = maxi(0, hunger - 1)
				return
	hunger = mini(hunger + 1, agents.size() * 10)

## Once a second: free beds and nobody hungry bank growth_rate() points toward the next settler
## (more with a food surplus); growth_target() banked = one arrives at the crate. Stalls (keeps
## the banked points) whenever the conditions fail. `growth` is in points since simfix2 (an older
## save's banked seconds read as points: a little progress lost, nothing breaks).
func _tick_growth() -> void:
	var rate := growth_rate()
	if rate <= 0:
		return
	growth += rate
	if growth < growth_target():
		return
	growth = 0
	var before := agents.size()
	add_colonists(1)
	if agents.size() > before:
		note_away("came", agents.size() - before)
		_event("A new settler has arrived. Population %d." % population())

## Once a second per finished ranch: breeding (a lamb per BREED_SECONDS per pair, up to the pen
## size) and wool growth (a fleece per WOOL_GROW_SECONDS per sheep, up to FLEECE_CAP). Integer
## accumulators only: no randomness, so breeding replays exactly.
func _tick_ranches() -> void:
	for b in buildings:
		if not b.done or b.kind != "ranch":
			continue
		var herd: int = b.herd
		var pen := int(def("ranch").pen)
		if herd >= 2 and herd + int(b.herd_inc) < pen:
			b.breed += herd / 2
			if b.breed >= Defs.BREED_SECONDS:
				b.breed -= Defs.BREED_SECONDS
				b.herd += 1
		if b.fleece < Defs.FLEECE_CAP:
			b.wool_t += herd
			if b.wool_t >= Defs.WOOL_GROW_SECONDS:
				b.wool_t -= Defs.WOOL_GROW_SECONDS
				b.fleece += 1

func _tick_regrow() -> void:
	var ready: Array = []
	for k in regrow:
		if regrow[k][0] <= tick:
			ready.append(k)
	for k in ready:
		var e: Array = regrow[k]
		regrow.erase(k)
		var p := Defs.key_tile(k)
		if ground.piles > 0 and ground.has_pile(k):   # lane hauling: no tree grows through a pile of logs
			regrow[k] = [tick + Hauling.REGROW_DELAY, e[1], e[2]]
			continue
		if world.tile(p.x, p.y) == e[1] and not world.blocked.has(k):
			world.set_tile(p.x, p.y, e[2])

## Once a second: cold exposure, storm damage (Hard), healing, getting back up.
func _tick_health() -> void:
	var dead: Array = []
	# fs-perf-2: warmth only matters when it is cold (by day `warm or not cold_now` is true and the cold branch is
	# off), so the campfire list and the per-colonist fire scan run at night only. Same writes as before.
	var fires: Array = campfire_tiles() if cold_now else []   # once, not per colonist (pop 60 x buildings spike)
	# fs-perf-3: not cold and no storm damage (every day block): nobody is hurt, everyone is warm, so each colonist
	# only cools off, heals and maybe gets up. Same writes; a.cold already int 0 is not written again (same value).
	if not cold_now and not (storm_now and Defs.STORM_DMG[difficulty] > 0):
		for a in agents:
			var cv = a.cold
			if not (cv is int and cv == 0):
				a.cold = maxi(0, cv - 3)
			var hp = a.hp
			if hp < Defs.COLONIST_HP:
				hp = mini(Defs.COLONIST_HP, hp + (Defs.HEAL_SHELTER if a.inside else Defs.HEAL_WARM))
				a.hp = hp
			if a.down and hp >= Defs.DOWN_UP_HP:
				a.down = false
		return
	for a in agents:
		var warm: bool = a.inside
		if warm:
			# fs-perf-3: indoors (every sleeper on a cold night): warm and out of the storm, so no damage; the same
			# cool, heal (shelter rate) and get-up writes as below, without the fire scan and damage checks.
			var cv = a.cold
			if not (cv is int and cv == 0):
				a.cold = maxi(0, cv - 3)
			var hp = a.hp
			if hp < Defs.COLONIST_HP:
				hp = mini(Defs.COLONIST_HP, hp + Defs.HEAL_SHELTER)
				a.hp = hp
			if a.down and hp >= Defs.DOWN_UP_HP:
				a.down = false
			continue
		if not warm and cold_now:
			var at := _agent_tile(a)
			for f: Vector2i in fires:
				if Defs.tile_dist(at, f) <= Defs.WARM_RADIUS:
					warm = true
					break
		var dmg := 0
		var cause := "the cold"
		if cold_now and not warm:
			a.cold += 1
			if a.cold > int(Defs.COLD_GRACE[difficulty]) * grace_pct / 100:   # lane sun-l3: Hard winter / snow
				dmg += Defs.COLD_DMG[difficulty]
		else:
			a.cold = maxi(0, a.cold - 3)
		if storm_now and not a.inside and Defs.STORM_DMG[difficulty] > 0:
			dmg += Defs.STORM_DMG[difficulty]
			cause = "the storm"
		if dmg > 0:
			if hurt(a, dmg, cause, true):
				dead.append([a, cause])
		elif a.hp < Defs.COLONIST_HP and (warm or not cold_now):
			a.hp = mini(Defs.COLONIST_HP, a.hp + (Defs.HEAL_SHELTER if a.inside else Defs.HEAL_WARM))
		if a.down and a.hp >= Defs.DOWN_UP_HP:
			a.down = false
	for e in dead:
		_kill(e[0], e[1])

## Lane fs-perf: every colonist, every tick (pop 500: 500 calls a tick, and the whole of a sleeping turn's colony cost).
## The task dictionary is read once and read again only after something that may replace it (_release, the shelter
## switch, CrewSail.tick, _think); a sheltering colonist's _work (an early return) is not called. Same reads, same
## writes, same order as before.
func _tick_agent(a: Dictionary) -> void:
	a.px = a.x
	a.py = a.y
	# Night, storms and injuries come first: drop the job (keep what you carry) and take shelter.
	var t: Dictionary = a.task
	var k: String = t.get("k", "")
	if (night_call and not (cit_fires and cit_host.works_late(a))) or a.down:   # citizens (lane gov-laws): fires
		if k != "shelter" and not (k == "wander" and t.get("s") == "out"):   # (climbing out of a gap: first off the roof)
			_release(a)
			a.wait = 0
			t = {"k": "shelter", "s": "go"}
			a.task = t
	elif k == "shelter":
		_release(a)            # morning / storm over: come out and get back to work
		a.wait = 0
		t = a.task
	if a.has("sv"):
		if CrewSail.tick(self, a):   # v0.2.3 crew boats (lane v023-crewsail): crossing to / from an island
			return
		t = a.task
	var w = a.wait             # (untyped: a loaded save's number keeps its type, as `a.wait -= 1` did)
	if w > 0:
		a.wait = w - 1
		if t.is_empty() or t.k == "shelter":   # lane closed-in: idle, or no roof for the night
			_ask_out(a)
		return
	if not a.path.is_empty():
		_move(a)
		return
	if t.is_empty():
		_think(a)
		t = a.task
		if t.is_empty():
			_ask_out(a)              # lane closed-in
			return
	if t.get("mv", false):
		t.mv = false
		_arrive(a)
	elif t.get("w", false):
		if t.k != "shelter":     # (sitting it out: _work's first line)
			_work(a)
		elif not a.inside:       # lane closed-in: he found no way to a bed and sits the night out where he is
			_ask_out(a)
	else:
		_go(a)

func _move(a: Dictionary) -> void:
	var path = a.path
	var ax = a.x               # lane fs-perf: the position read once (untyped: same values and types as a.x / a.y)
	var ay = a.y
	var nk: int = path[path.size() - 1]
	var n := Defs.key_tile(nk)
	# Stage 2 (pop 60 cost): check the next tile once per step, when leaving a tile centre,
	# not on every tick of the ~11-tick walk between centres.
	if posmod(ax, Defs.SUB) == Defs.SUB / 2 and posmod(ay, Defs.SUB) == Defs.SUB / 2 \
			and not world.passable(n.x, n.y) \
			and not (a.task.get("s") == "out" and path.size() > 1 and _own_roof(nk)):   # lane closed-in: over a building
		a.path.clear()           # something was built in the way: plan again next tick
		a.task.mv = false
		return
	var tx := n.x * Defs.SUB + Defs.SUB / 2
	var ty := n.y * Defs.SUB + Defs.SUB / 2
	var dx := Defs.wrap_delta_sub(tx, ax)
	var dy: int = ty - ay
	var sp: int = pl_diag if (dx != 0 and dy != 0) else (pl_even if ((n.x + n.y) & 1) == 0 else pl_odd)   # (gravity: lane planet-rules)
	var on_road := false
	if not roads.is_empty() or not _dk.is_empty():
		var here := Defs.tkey(ax / Defs.SUB, ay / Defs.SUB)
		on_road = roads.has(here) or _dk.has(here)
	if on_road:
		sp = sp * Defs.ROAD_SPEED_PCT / 100   # v0.2.2: a bridge deck is road
	var pct := move_pct
	if a.cold > 0:
		pct = pct * Defs.COLD_SLOW_PCT / 100
	if a.down:
		pct = pct * Defs.DOWN_SPEED_PCT / 100
	if a.get("ls", 0) == Families.ELDER: pct = pct * Families.ELDER_WALK_PCT / 100   # lane families: elders walk slower
	if a.carry >= 0:
		pct = pct * Hauling.carry_pct(a) / 100   # lane hauling: heavy loads slow the carrier
	if pct < 100:
		sp = maxi(1, sp * pct / 100)
	ax = posmod(ax + clampi(dx, -sp, sp), Defs.WORLD_W_SUB)
	ay += clampi(dy, -sp, sp)
	a.x = ax
	a.y = ay
	if ax == tx and ay == ty:
		a.path.pop_back()

static func _agent_tile(a: Dictionary) -> Vector2i:
	return Vector2i(a.x / Defs.SUB, a.y / Defs.SUB)

# --- Shut in between buildings (lane closed-in) ----------------------------------------
## A building or a site put on the last open side of the tile a colonist stands on shut him in for good (weeks in
## every town measured). He now walks out over the buildings, as if squeezing between them, to the nearest open ground
## he can reach the crate from. Integers and fixed orders only; nothing kept but the walk itself (task, path).

## Do buildings close all four sides of the colonist's tile? (A step past a corner needs both sides open: Pathfind.)
## Four look-ups at most, one for nearly everybody. Walls, water and cliffs alone never answer yes.
func _shut_in(a: Dictionary) -> bool:
	var x: int = a.x / Defs.SUB
	var y: int = a.y / Defs.SUB
	var own := false
	for d: Vector2i in D4:
		if world.passable(x + d.x, y + d.y):
			return false
		own = own or _own_roof(Defs.tkey(x + d.x, y + d.y))
	return own

## Someone with nothing to do asks once a game hour if he stands in a closed pocket, and walks out if there is a way.
## Whose hour it is follows from the tick and his id, so nothing is kept: up to 750 ids never ask two in one tick, and
## ids 750 apart have hours of 750, 751, 752, ... ticks: one who looks in vain never holds up the same other for good.
func _ask_out(a: Dictionary) -> void:
	if _ask_due(a) and _out_left > 0 and _in_pocket(a):
		_climb_out(a)

func _ask_due(a: Dictionary) -> bool:
	var id: int = a.id
	return tick % (OUT_ASK + id / OUT_ASK) == id % OUT_ASK

## Is all the open ground he can walk to at most `most` tiles, with an own building beside it and not the crate (_way_out
## finds nothing there)? Stops at the next tile. (The walking code's own tile test: a gate, a bridge or a road is open
## ground. Corners need both sides open.)
func _in_pocket(a: Dictionary, most := OUT_POCKET) -> bool:
	var q := PackedInt32Array([Defs.tkey(a.x / Defs.SUB, a.y / Defs.SUB)])
	var own := false
	var i := 0
	while i < q.size():
		var x := q[i] % Defs.WORLD_W
		var y := q[i] / Defs.WORLD_W
		i += 1
		for d: Vector2i in D4:
			var nk := Defs.tkey(x + d.x, y + d.y)
			if not world.passable(x + d.x, y + d.y):
				own = own or _own_roof(nk)
			elif not q.has(nk):
				if q.size() >= most:
					return false
				q.append(nk)
	if not own or buildings.is_empty():
		return false
	var ring := _ring_goals(_crate_of(_agent_tile(a)))
	for k: int in q:
		if ring.has(k):
			return false
	return true

## Where the way out has to lead: on an island claim to its outpost, else to the crate.
func _crate_of(p: Vector2i) -> Dictionary:
	var ob = building(claim_op_at(p)) if op_count() > 0 else null
	return buildings[0] if ob == null else ob

## A tile of one of this colony's own buildings or sites that stands on land (a dock on water is no way out; walls,
## another colony's buildings and civ towns neither).
func _own_roof(k: int) -> bool:
	return _by_id.has(int(world.blocked.get(k, 0))) and Defs.is_passable(world.tile(k % Defs.WORLD_W, k / Defs.WORLD_W))

## Starts the walk out if there is one. The load stays in his hands, his job and his orders stay his.
## One look per colony and tick (a wall of houses round a square shuts in many at once): the callers ask _out_left first.
## A walk that has to wait for its turn is tried again next tick, in the order of `agents`, which is saved (_go).
func _climb_out(a: Dictionary) -> bool:
	_out_left -= 1
	var way := _way_out(_agent_tile(a))
	if way.is_empty():
		return false
	_release(a)
	a.erase("pf")
	a.wait = 0
	a.task = {"k": "wander", "s": "out", "t": int(way[0]), "mv": true}
	a.path = way
	return true

## The way out of the pocket round p: tile keys, the open ground first and the first step last (as Pathfind.find), []
## if p is in no pocket or there is no way. The fewest building tiles first, then the fixed order of the search.
func _way_out(p: Vector2i) -> Array:
	if buildings.is_empty():
		return []
	var hb := _crate_of(p)
	var ring := _ring_goals(hb)
	var start := Defs.tkey(p.x, p.y)
	var from := {start: -1}            # tile key -> the tile before it
	var cur := PackedInt32Array([start])
	var i := 0
	while i < cur.size():              # the pocket: all the open ground he can walk to
		var k := cur[i]
		i += 1
		if ring.has(k):
			return []
		for d: Vector2i in D4:
			var n := Vector2i(posmod(k % Defs.WORLD_W + d.x, Defs.WORLD_W), k / Defs.WORLD_W + d.y)
			var nk := Defs.tkey(n.x, n.y)
			if from.has(nk) or not world.passable(n.x, n.y):
				continue
			if cur.size() >= Defs.REACH_FLOOD_TILES:
				return []              # that is no pocket
			from[nk] = k
			cur.append(nk)
	var bad := {}                      # open ground that does not lead home
	var tries := 0
	for step in OUT_MAX + 1:           # building tiles behind him: 0, 1, 2, ...
		var next := PackedInt32Array()
		for k: int in cur:
			for d: Vector2i in D4:
				var n := Vector2i(posmod(k % Defs.WORLD_W + d.x, Defs.WORLD_W), k / Defs.WORLD_W + d.y)
				var nk := Defs.tkey(n.x, n.y)
				if from.has(nk) or bad.has(nk):
					continue
				if world.passable(n.x, n.y):
					_paths_left -= 1   # (may go below 0: the next searches wait for the next tick)
					if Pathfind.find(world, n, ring, center(hb)) != null:
						var way: Array = [nk]
						var b := k
						while b != start:
							way.append(b)
							b = from[b]
						return way
					tries += 1
					if tries >= OUT_TRIES:
						return []
					_same_ground(nk, bad)
				elif step < OUT_MAX and _own_roof(nk):
					from[nk] = k
					next.append(nk)
		if next.is_empty():
			return []
		cur = next
	return []

## Adds the open ground joined to tile k to `into`, at most 64 tiles of it.
func _same_ground(k: int, into: Dictionary) -> void:
	var q := PackedInt32Array([k])
	into[k] = true
	var i := 0
	while i < q.size() and q.size() < 64:
		var x := q[i] % Defs.WORLD_W
		var y := q[i] / Defs.WORLD_W
		i += 1
		for d: Vector2i in D4:
			var nk := Defs.tkey(x + d.x, y + d.y)
			if not into.has(nk) and world.passable(x + d.x, y + d.y):
				into[nk] = true
				q.append(nk)

# --- Deciding what to do -------------------------------------------------------------

func _think(a: Dictionary) -> void:
	if a.carry >= 0:
		_think_carrying(a)
		return
	if cit_jobs and int(a.get("job", 0)) == DefsCit.Job.STUDY and int(a.get("ls", 0)) == Families.CHILD:
		cit_host._study(a, int(a.get("jt", 0)))   # v0.2.1 jobs (lane v021-hooks): a seated child goes to school
		return
	if families != null and families.think_child(self, a): return   # lane families: children play near home, no work or orders
	if orders != null and orders.think(self, a):   # lane orders: a player order comes before the job
		return
	if cit_host != null and orders != null and int(a.get("gov", 0)) == 1 and orders.crew_dig(self, a):
		return                                     # lane v021-qol2: the crew dig out a granted stump petition first
	if cit_host != null and cit_host.think(a):     # citizens: gathering by hand for the family, the crew's logs
		return
	if a.b != 0:
		var b = building(a.b)
		if b == null:
			a.b = 0
		else:
			_think_worker(a, b)
			if a.task.is_empty() and a.wait >= 60 and orders != null:   # lane command: their job has nothing to do:
				orders.free_pick(self, a)                                # a tile of an open work area meanwhile
			return
	if _idle_left == 0:
		return                 # lane dawn: this tick's idle searches are used up: look again next tick
	if _idle_left > 0:
		_idle_left -= 1
	# Lane dawn: capacity() (a walk over every building) was asked 10-30 times per idle search (room_for in each
	# _haul_out try, find_haul, food_room...), 2 of its 2.5 ms late game. Nothing an idle search does finishes,
	# places or removes a building or completes research (it only hands out a task and reservations), so storage
	# capacity cannot change inside it: compute it once and hold it.
	_cap_hold = -1
	_cap_hold = capacity()
	_think_idle(a)
	_cap_hold = -1

## Goods in hand and no job (a dropped job, a failed path, a leftover): into storage, as much
## as fits (QA-1: partial drop-offs, the rest stays in hand); with no room, to a site or a
## staffed workshop that needs them; else wait for room.
func _think_carrying(a: Dictionary) -> void:
	var r: int = a.carry
	if int(a.b) != 0 and op_count() > 0:   # v0.2.3 outposts (lane out-colony): a claim's goods go to its store
		var wb = building(a.b)
		var op := claim_op(wb) if wb != null else 0
		var ob = building(op) if op > 0 else null
		if op > 0 and not (ob != null and _skip_unreachable(ob)):
			# navy-slow: a claim store nobody can walk to (QA-1 flag, set by the failed walk) is skipped like any
			# unreachable building until UNREACH_RETRY_TICKS pass: the load goes the home way below. Before, the
			# colonist re-picked the same store every 31 ticks, ran a far search (4x MAX_EXPAND, ~0.5 s) that failed
			# again, and never set the load down (a 10x slower shared sim from day 23 of the 2-player navy soak).
			var m := mini(a.amt, Outp.store_room(self, op))
			if m > 0:
				a.task = {"k": "haul", "s": "dst", "from": -1, "to": op, "r": r, "n": m, "ost": op}
			else:
				a.wait = 60                # the store is full: hold the load until porters make room
			return
	var n := mini(a.amt, room_for(r))
	if n > 0:
		storage_incoming += n
		a.task = {"k": "haul", "s": "dst", "from": -1, "to": 0, "r": r, "n": n}
		return
	for b in buildings:
		if _skip_unreachable(b) or (cit_host != null and int(b.get("own", 0)) != int(a.get("co", 0))):
			continue                       # citizens: goods in hand go only to their owner's buildings
		var want := 0
		if not b.done:
			want = int(Defs.cost_of(b)[r]) - b.delivered[r] - b.incoming[r]
		elif b.workers > 0 and def(b.kind).has("recipe") and int(def(b.kind).recipe["in"]) == r:
			want = Automation.in_cap(b) - b.inp[r] - b.inp_inc[r]
		elif b.workers > 0 and def(b.kind).has("craft") and _takes_input(b, r):
			want = Automation.in_cap(b) - b.inp[r] - b.inp_inc[r]
		n = mini(a.amt, want)
		if n > 0:
			if b.done:
				b.inp_inc[r] += n
			else:
				b.incoming[r] += n
			a.task = {"k": "haul", "s": "dst", "from": -1, "to": b.id, "r": r, "n": n}
			return
	if Hauling.is_ground_res(r):      # lane hauling: nowhere takes it: set it down, it waits on the ground
		ground.drop(self, r, a.amt, _agent_tile(a))
		a.carry = -1
		a.amt = 0
		return
	a.wait = 60

func _think_worker(a: Dictionary, b: Dictionary) -> void:
	if b.kind == Outp.KIND:
		_think_porter(a, b)          # v0.2.3 outposts (lane out-colony): the outpost's workers are porters
		return
	var d := def(b.kind)
	if Industry.worker_pre(self, a, b):     # stage 3: fires, production targets
		return
	var on_ground: int = ground.owned_free(b.id) if ground.by_owner.has(b.id) else 0   # lane hauling
	if _avail_out_total(b) + on_ground >= Levels.out_cap(b):
		if not _haul_out(a, b, 1):
			var gk: int = ground.find_haul(self, a, b.id) if on_ground > 0 else -1   # carry our own piles in
			if gk < 0 or not ground.start_haul(self, a, gk):
				a.wait = 60
		return
	if d.has("craft") or Industry.uses_crafts(d):   # v0.2.1 L12: menu workshops (smithy, arsenal...) have only "crafts"
		Industry.think_craft(self, a, b)
		return
	if b.kind == Pad.KIND:
		Pad.think(self, a, b)
		return
	if d.has("gather"):
		var tk := _find_gather(b, d.gather, int(d.radius))
		if tk < 0:
			a.wait = 90
			_check_exhausted(b)
			return
		if int(b.get("dry", 0)) != DRY_FAR or not _town_quarry(b):   # rock-path: found is not reached: only cut stone or
			b.erase("dry")                                           # _try_rock ends that mark
		reserved[tk] = a.id
		a.task = {"k": "gather", "s": "go", "b": b.id, "t": tk}
	elif d.has("recipe"):
		var rd := Levels.row(b)   # LV-B2: a recipe building (sawmill, mill, bakery, weaver) takes a level's batch too
		var rc: Dictionary = rd.recipe
		var r_in: int = rc["in"]
		if b.inp[r_in] >= int(rc.in_n) * Levels.batch_of(rd):
			a.task = {"k": "mill", "s": "go", "b": b.id}
		elif b.inp_inc[r_in] > 0:
			a.wait = 30
		elif not _haul_in(a, b, r_in):
			a.wait = 60
	elif b.kind == "ranch":
		_think_rancher(a, b)
	elif b.kind == "farm":
		if Levels.lv(b) >= Levels.FARM_INDOOR:   # lane farm-levels: a greenhouse and up grows indoors
			Industry.think_craft(self, a, b)
			return
		var job := _farm_job(b)
		if job.is_empty():
			a.wait = 60
			return
		reserved[job[0]] = a.id
		a.task = {"k": "farm", "s": "go", "b": b.id, "t": job[0], "op": job[1]}
	else:
		a.wait = 90

func _think_idle(a: Dictionary) -> void:
	if Hazards.think_douse(self, a):          # stage 3: fires first
		return
	if think_army(a):
		return
	# 1. Supply construction sites (QA-1: skipping, for a while, sites nobody can walk to).
	var cit_on := cit_host != null
	for b in idle_blds()[IB_OPEN]:
		if b.done or _skip_unreachable(b) or (cit_on and not cit_host.may_site(a, b)):   # citizens: own sites only
			continue
		var cost: Array = Defs.cost_of(b)
		for r in Defs.RES_COUNT:
			var rem: int = cost[r] - b.delivered[r] - b.incoming[r]
			var avail: int = stock[r] - stock_reserved[r]
			if cit_on and rem > 0:
				avail = mini(avail, cit_host.avail_for(b, r))   # citizens: from the owner's share
			if rem > 0 and avail > 0:
				var n := mini(Defs.CARRY_MAX, mini(rem, avail))
				stock_reserved[r] += n
				b.incoming[r] += n
				a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": r, "n": n}
				return
	# 2. Build supplied sites.
	for b in idle_blds()[IB_OPEN]:
		if b.done or not _supplied(b) or _skip_unreachable(b) or (cit_on and not cit_host.may_site(a, b)):
			continue
		if _count_tasks("build", b.id) < (MAX_BUILDERS if not b.has("lv") else Levels.max_builders(int(b.lv))):
			a.task = {"k": "build", "s": "go", "b": b.id}
			return
	# v0.2.4 LV-B: upgrade steps (supply, then build) after the open sites; one empty check when none.
	if not _upg.is_empty() and Levels.think_upgrade(self, a, cit_on):
		return
	# Stage 3: repairs and high-priority buildings before the normal steps 3-4, low priority after.
	if Automation.idle_first(self, a):
		return
	if orders != null and orders.free_pick(self, a, 2):   # lane command: high-priority open work areas
		return
	# 3. Empty building outputs into storage: food first (any amount while stored food is
	# short), then the fullest, counting only what storage has room for (QA-1).
	var best = null
	var best_n := 2
	var room_food := room_for(R.FOOD)
	var room_other := room_for(R.LOGS)
	var food_short := food_stored() < agents.size() * 2
	var op_n_live := op_count() > 0      # v0.2.3 outposts (lane out-colony)
	for b in idle_blds()[IB_OUT]:
		if not b.done or int(def(b.kind).cap) == 0:
			continue                       # only staffed kinds ever hold output
		# Lane perf-city2: the same integer sums without a call per good: all goods, then the food ones (_FOOD_RES).
		var ov = b.out
		var orv = b.out_res
		if ov == orv and not op_n_live:
			continue                       # fs-perf-2: the ov == orv skip below, first (with outposts it waits: claim_op memo as before)
		if _skip_unreachable(b):
			continue
		if Automation.prio(b) != 1:
			continue                       # high / low priority: Automation.idle_first / idle_last
		if op_n_live and claim_op(b) > 0:
			continue                       # v0.2.3 outposts (lane out-colony): its own workers carry it to the outpost
		if ov == orv:
			continue                       # lane fs-perf: nothing unreserved, so every sum below is 0 and n 0 never beats best_n 2
		var tot := 0
		for r in Defs.RES_COUNT:
			tot += int(ov[r] - orv[r])
		var nf := 0
		for r in _FOOD_RES:
			nf += int(ov[r] - orv[r])
		var no := tot - nf
		nf = mini(nf, room_food)
		no = mini(no, room_other)
		var n := nf + no
		if nf > 0 and (food_short or nf > 2):
			n += 1000
		if n > best_n:
			best = b
			best_n = n
	if orders != null and orders.free_pick_vs_haul(self, a, best):   # lane integ3: Normal work areas vs hauling, nearest first
		return
	if best != null and _haul_out(a, best, 1):
		return
	# 3b (lane hauling). Carry what lies on the ground (logs, stone, ore, coal; a trunk is cut first) to storage.
	var gk: int = ground.find_haul(self, a)
	if gk >= 0 and ground.start_haul(self, a, gk):
		return
	# 4. Feed staffed production buildings (sawmill, mill, bakery, weaver, mason) from storage.
	for b in idle_blds()[IB_FEED]:
		if b.done and b.workers > 0 and def(b.kind).has("recipe") and Automation.prio(b) == 1 and not _skip_unreachable(b) 				and not (cit_on and cit_host.pub_stocked(b)) and _haul_in(a, b, int(def(b.kind).recipe["in"])):
			return
	if Automation.idle_last(self, a):
		return
	if orders != null and orders.free_pick(self, a):      # lane command: normal / low open work areas
		return
	# 5. Nothing to do: wander near the crate. v0.2.1 Bug 14: only onto ground joined to the crate (crate_reach), so a
	# pick across the river, behind the watchtowers or in a pocket between buildings is never a search that fails;
	# after PF_HOME failed searches in a row (cut off from the crate: walled in, landed on the far bank) walk home to
	# the crate's ring instead, each failure waiting longer (_go), so a stranded colonist costs a search every 10 s.
	var p := Vector2i(posmod(home.x + rng.randi_range(-4, 4), Defs.WORLD_W), home.y + rng.randi_range(-4, 4))
	if int(a.get("pf", 0)) >= PF_HOME and not buildings.is_empty():
		var ring: Array = _ring_goals(buildings[0]).keys()
		if not ring.is_empty():
			strand_stats[1] += 1
			a.task = {"k": "wander", "s": "go", "t": int(ring[posmod(p.x * 7 + p.y, ring.size())])}
			return
	if crate_reach(p, WANDER_R):
		a.task = {"k": "wander", "s": "go", "t": Defs.tkey(p.x, p.y)}
	else:
		a.wait = 30

## The army jobs an idle colonist takes before any other (after fires): defences restock (H9), turret ammo (supply
## H5), wall upgrades (v0.2.1 L11). True = a task. O(1) when the colony has none of them. v0.2.1 crew: also the
## citizens crew's first look (host_colony._think), whose hand gathering otherwise came before _think_idle every
## time, so in a citizens game nobody ever restocked a turret, re-armed a mine or upgraded a wall.
func think_army(a: Dictionary) -> bool:
	if _def_gate[0] != 0 or _sup_gate[0] != 0:   # army-perf-n1: both 0 = defences empty and no army turret row (no-op)
		if defences != null and not defences.is_empty():   # army wave 1: no pieces = no job and no own ammo request
			if _think_arm(a):                               # defences H9: restock
				return true
			if supply != null and _think_supply(a):         # supply H5: turret ammo (_supply_own walks defences.t_key)
				return true
		elif supply != null and supply.has_rows() and _think_supply(a):   # wire-d4: army turret rows only (O(1) when none)
			return true
	return (_wupg_dirty or not _wupg.is_empty()) and _think_wupg(a)   # v0.2.1 L11: wall upgrades (O(1) when none)

## Army wave 1 (defences H9): an idle colonist takes the neediest open restock job of this colony's defences (gun
## turret ammo, a sprung trap's iron): reserves the goods in storage, claims the job and walks storage -> piece (task
## "arm": s "src" -> "dst", j = the piece's tile key). Nothing in stock: no claim. A piece this colonist could not
## reach is skipped by it for UNREACH_RETRY_TICKS (agent key "ask" = [key, until tick], saved with the agent).
## v0.2.1 L11 (L10 item 6): the job comes from job_find_v021 / job_want_v021 (every gun kind, spikes and mines);
## iron goods ("ammo" crates, "iron") come from storage as before, armoury goods ("shot", "cartridges", "shells",
## "landmine") from colony.arms (task key "it" = the item; taken at pickup, best grade first; no reservation). A pick
## whose armoury good the colony has none of falls back to _arm_find_stocked, so an empty mg nest / sprung mine
## never blocks the other jobs. With no armoury goods this is exactly the wave-1 job (same pick, same carry).
func _think_arm(a: Dictionary) -> bool:
	var shot: int = arms.total(ArmsItems.Arms.SHOT) if arms != null else 0
	var k: int = defences.job_find_v021(pid)
	if k < 0:
		return false
	var want: Array = defences.job_want_v021(k, shot)
	if not want.is_empty() and _arm_item_short(String(want[0])):
		k = _arm_find_stocked(shot)
		if k < 0:
			return false
		want = defences.job_want_v021(k, shot)
	var sk = a.get("ask")
	if sk != null and int(sk[0]) == k and tick < int(sk[1]):
		return false
	if want.is_empty():
		return false
	var item: int = DefencesScr.ammo_item_of(String(want[0]))
	if item >= 0:
		var n_it := mini(ARM_ITEM_CARRY, mini(int(want[1]), arms.total(item)))
		if n_it <= 0 or defences.job_claim_v021(k, int(a.id), tick, shot).is_empty():
			return false
		a.task = {"k": "arm", "s": "src", "j": k, "r": -1, "n": n_it, "it": item, "gd": String(want[0])}
		return true
	if not Defs.ARMY_JOB_RES.has(want[0]):
		return false
	var r: int = Defs.ARMY_JOB_RES[want[0]]
	var avail: int = stock[r] - stock_reserved[r]
	if cit != null:
		avail = mini(avail, cit.public_stock(r))   # citizens: from the public share
	var n := mini(Defs.CARRY_MAX, mini(int(want[1]), avail))
	if n <= 0 or defences.job_claim_v021(k, int(a.id), tick, shot).is_empty():
		return false
	stock_reserved[r] += n
	a.task = {"k": "arm", "s": "src", "j": k, "r": r, "n": n}
	return true

## True when `good` is an armoury item this colony has none of (iron goods never are: their shortage keeps the
## wave-1 behaviour of waiting for iron).
func _arm_item_short(good: String) -> bool:
	var item: int = DefencesScr.ammo_item_of(good)
	return item >= 0 and (arms == null or arms.total(item) <= 0)

## job_find_v021's order (lowest fill first, sprung traps 0 %, ties to the lower key) over this colony's open jobs
## whose good it has (see _arm_item_short). -1 none.
func _arm_find_stocked(shot: int) -> int:
	var d = defences
	var best := -1
	var bp := 101
	if d.supply == null:
		for i in d.t_key.size():
			if d.t_pid[i] != pid or d.t_claim[i] >= 0:
				continue
			var g: int = d._gun(i)
			var cap: int = DefencesScr.G_CAP[g]
			if d.t_ammo[i] * 100 > cap * DefencesScr.REQ_PCT or _arm_item_short(DefencesScr.restock_good(g, shot)):
				continue
			var p: int = d.t_ammo[i] * 100 / maxi(1, cap)
			if p < bp or (p == bp and d.t_key[i] < best):
				bp = p
				best = d.t_key[i]
	for i in d.r_key.size():
		if d.r_pid[i] != pid or d.r_armed[i] != 0 or d.r_claim[i] >= 0:
			continue
		if d.r_kind[i] == DefencesScr.TRAP_MINE and _arm_item_short("landmine"):
			continue
		if 0 < bp or d.r_key[i] < best:
			bp = 0
			best = d.r_key[i]
	return best

func _arm_pickup(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if t.has("it"):                      # v0.2.1 L11: armoury goods (held in the task, not in hand)
		var rows: Array = arms.take_best(int(t.it), int(t.n)) if arms != null else []
		var got := 0
		for row in rows:
			got += int(row[1])
		t.s = "dst"
		if got <= 0:
			_arm_unclaim(t, int(a.id))
			_end(a)
			return
		t.n = got
		t.g = int(rows[0][0])            # refunds go back at the best grade taken
		return
	var r: int = t.r
	var n: int = t.n
	stock_reserved[r] -= n
	var take := mini(n, stock[r])        # stock may have gone (stock_take): carry what is left
	if cit != null:
		a.co = 0
		a.cl = 1
		take = cit.take(0, r, take)
	stock[r] -= take
	t.s = "dst"
	if take <= 0:
		_arm_unclaim(t, int(a.id))
		_end(a)
		return
	t.n = take
	a.carry = r
	a.amt = take

func _arm_deliver(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if t.has("it"):                      # v0.2.1 L11: armoury goods; what does not fit goes back to the armoury
		var used_it := 0
		if defences != null:
			used_it = clampi(defences.job_deliver_v021(int(t.j), String(t.gd), int(t.n), int(a.id), tick), 0, int(t.n))
			defences.job_unclaim_by(int(a.id))
		_arm_refund(t, int(t.n) - used_it)
		_end(a)
		return
	var used := 0
	if t.has("sp"):                      # supply H5: crates -> rounds; a partly used crate is used up (as own mode)
		if supply != null and a.carry == int(t.r):
			var rpc: int = Defs.ARMY_ROUNDS_PER_CRATE
			var put: int = supply.deliver(int(t.j), "ammo", mini(a.amt, int(t.n)) * rpc, int(a.id), tick)
			used = clampi((put + rpc - 1) / rpc, 0, a.amt)
			supply.unclaim_by(int(a.id))
	elif defences != null and a.carry == int(t.r):
		used = clampi(defences.job_deliver_v021(int(t.j), "iron", mini(a.amt, int(t.n)), int(a.id), tick), 0, a.amt)
		defences.job_unclaim_by(int(a.id))
	a.amt -= used
	if a.amt <= 0:
		a.carry = -1
		a.amt = 0
	_end(a)                              # what did not fit stays in hand: _think_carrying takes it back

## v0.2.1 L11: the Sim's wall_upgrade / wall_upgrade_cancel commands call this so the pending list is rebuilt.
func wupg_dirty() -> void:
	_wupg_dirty = true

## v0.2.1 L11 (L10 item 2): an idle colonist takes the lowest-key wall piece of this colony with an upgrade ordered
## that nobody works yet (one worker each) and walks there (task "wupg", b = the tile key); the work ends with
## walls.upgrade_finish (_wupg_finish). A piece this colonist could not reach is skipped through "ask".
func _think_wupg(a: Dictionary) -> bool:
	if _wupg_dirty:
		_wupg_dirty = false
		_wupg.clear()
		for kk in walls.sorted_keys():
			var p := Defs.key_tile(kk)
			if walls.upgrade_pending_at(p.x, p.y) >= 0 and walls.pid_at(p.x, p.y) == pid:
				_wupg.append(kk)
	var sk = a.get("ask")
	for kk in _wupg:
		var p := Defs.key_tile(kk)
		if walls.upgrade_pending_at(p.x, p.y) < 0 or walls.pid_at(p.x, p.y) != pid or _count_tasks("wupg", kk) > 0:
			continue
		if sk != null and int(sk[0]) == kk and tick < int(sk[1]):
			continue
		a.task = {"k": "wupg", "s": "go", "b": kk}
		return true
	return false

## The upgrade work is done: the piece becomes its new kind (walls keeps its hp %, the blocking class and the gate
## state). A gun piece re-registers with the defences so its gun, ammo good and cap are the new kind's (it starts
## empty: the new gun takes a different round; the restock job fills it).
func _wupg_finish(a: Dictionary) -> void:
	var p := Defs.key_tile(int(a.task.b))
	if walls.upgrade_pending_at(p.x, p.y) >= 0 and walls.pid_at(p.x, p.y) == pid and walls.upgrade_finish(p.x, p.y):
		var kd: int = walls.kind_at(p.x, p.y)
		if defences != null and Walls.is_gun(kd):
			defences.remove_turret(p.x, p.y)
			defences.add_turret(p.x, p.y, pid, tick, false)
		_wupg_dirty = true
		_event("A %s is finished." % Walls.kind_name(kd).replace("_", " "))
	_end(a)

## v0.2.1 L11: n armoury goods of an "arm" task carried (s "dst") go back to colony.arms at grade t.g.
func _arm_refund(t: Dictionary, n: int) -> void:
	if n > 0 and arms != null and t.s == "dst":
		arms.add(int(t.it), int(t.get("g", 0)), n)

## The "arm" task's claim goes back to whoever issued it: the Supply ("sp", turret ammo) or the Defences.
func _arm_unclaim(t: Dictionary, id: int) -> void:
	if t.has("sp"):
		if supply != null:
			supply.unclaim_by(id)
	elif defences != null:
		defences.job_unclaim_by(id)

## Army wave 1 (supply H5): with the Sim's Supply bound to the defences (defences H8) a gun turret's restock is a
## supply request (defences.job_find then offers traps only). An idle colonist takes the most urgent open request
## of THIS colony's turrets, reserves ammo crates in storage (1 iron = Defs.ARMY_ROUNDS_PER_CRATE rounds; no ammo
## good yet), claims it and walks storage -> turret as the "arm" task marked "sp": 1; supply.deliver takes the
## rounds. Nothing in stock: no claim. Cost: one supply.find_request scan of the turret keys; -1 (no open request
## anywhere) ends it. Unreachable turrets are skipped through the agent's "ask" key, as for the H9 job.
func _think_supply(a: Dictionary) -> bool:
	var k: int = supply.find_request("ammo")
	if k < 0:
		return false
	k = _supply_own(k)
	if k < 0:
		return false
	var sk = a.get("ask")
	if sk != null and int(sk[0]) == k and tick < int(sk[1]):
		return false
	var r: int = Defs.ARMY_JOB_RES["ammo"]
	var rpc: int = Defs.ARMY_ROUNDS_PER_CRATE
	var avail: int = stock[r] - stock_reserved[r]
	if cit != null:
		avail = mini(avail, cit.public_stock(r))   # citizens: from the public share
	if mini(avail, int(supply.request_amount(k, "ammo"))) <= 0:
		return false
	var rounds: int = supply.claim_request(k, "ammo", int(a.id), tick)   # cap - current (>= the open amount)
	var n := mini(Defs.CARRY_MAX, mini((rounds + rpc - 1) / rpc, avail))
	if n <= 0:
		if rounds > 0:
			supply.unclaim_by(int(a.id))
		return false
	stock_reserved[r] += n
	a.task = {"k": "arm", "s": "src", "j": k, "r": r, "n": n, "sp": 1}
	return true

## The most urgent open, unclaimed ammo request among this colony's turrets (defences.t_pid == pid): `first` (the
## sim-wide most urgent) when it is ours, else the fewest rounds, ties to the lower key (all turrets share one cap,
## so this is supply's own order). -1 none. wire-d4 (Left 7): this colony's army turret rows (F_FIXED gun_turret unit
## rows, supply keys _SUP_ROW + u, owned by the row's faction's pid) are restocked the same way; a row wins over the
## defences pick only on a strictly lower fill (ties to the lower key = the defences one). No rows: one O(1) check.
const _SUP_ROW := 1 << 30   # = combat.gd SUP_ROW = supply.ROW_KEY

func _supply_own(first: int) -> int:
	if first >= _SUP_ROW and supply.row_pid(first) == pid:
		return first
	var tk: PackedInt32Array = defences.t_key if defences != null else PackedInt32Array()
	var tp: PackedInt32Array = defences.t_pid if defences != null else PackedInt32Array()
	var best := -1
	var best_amt := 0
	for i in tk.size():
		if tp[i] != pid:
			continue
		var key: int = tk[i]
		if key == first:
			return first
		if int(supply.request_amount(key, "ammo")) <= 0 or int(supply.claimed_by(key, "ammo")) >= 0:
			continue
		var am: int = supply.turret_amount(key, "ammo")
		if best < 0 or am < best_amt or (am == best_amt and key < best):
			best = key
			best_amt = am
	if supply.has_rows():
		var rk: int = supply.own_row_request(pid, "ammo")
		if rk >= 0 and (best < 0 or supply.fill_bp(rk, "ammo") < supply.fill_bp(best, "ammo")):
			best = rk
	return best

## Ranch worker: shear ready fleeces, butcher a sheep when the pen is crowded, else bring in
## wild grazers while the pen holds fewer than RANCH_CAPTURE_UNTIL, else wait.
func _think_rancher(a: Dictionary, b: Dictionary) -> void:
	if b.fleece > 0:
		b.fleece -= 1                     # claimed: given back if the job is dropped
		a.task = {"k": "tend", "s": "go", "b": b.id, "op": "shear"}
	elif b.herd >= Defs.RANCH_BUTCHER_AT:
		b.herd -= 1
		a.task = {"k": "tend", "s": "go", "b": b.id, "op": "butcher"}
	elif b.herd + b.herd_inc < Defs.RANCH_CAPTURE_UNTIL and creatures != null:
		var c = _find_grazer(b)
		if c == null:
			a.wait = 90
			return
		c.held = a.id
		b.herd_inc += 1
		a.task = {"k": "herd", "s": "go", "b": b.id, "c": c.id}
	else:
		a.wait = 90

## Nearest wild grazer within the ranch's radius that nobody is already fetching (id order on
## ties = deterministic). Fleeing ones are skipped.
func _find_grazer(b: Dictionary):
	var c0 := center(b)
	var r := int(def(b.kind).radius)
	var best = null
	var best_d := 1 << 30
	var skip := {}
	var keep: Array = []
	for e in b.skip:
		if e[1] > tick:
			skip[e[0]] = true
			keep.append(e)
	b.skip = keep
	for c in creatures.list:
		if c.k != Defs.Creature.GRAZER or c.hp <= 0 or c.s == "flee" or int(c.get("held", 0)) != 0 \
				or skip.has(-int(c.id)) or int(c.get("wall", 0)) > tick:
			continue
		var d := Defs.tile_dist(c0, Vector2i(c.x / Defs.SUB, c.y / Defs.SUB))
		if d <= r and d < best_d:
			best = c
			best_d = d
	return best

## Penned sheep go back to the wild next to the ranch (deconstruct).
func _free_sheep(b: Dictionary, n: int) -> void:
	if creatures == null:
		return
	var ring := _ring_goals(b).keys()
	for i in n:
		if ring.is_empty():
			break
		var p := Defs.key_tile(ring[i % ring.size()])
		var c: Dictionary = creatures.spawn(Defs.Creature.GRAZER, p)
		c.t = 30 + i * 7

func _supplied(b: Dictionary) -> bool:
	var cost: Array = Defs.cost_of(b)
	for r in Defs.RES_COUNT:
		if b.delivered[r] < cost[r]:
			return false
	return true

func _count_tasks(kind: String, bid: int) -> int:
	var n := 0
	for a in agents:
		if a.task.get("k", "") == kind and int(a.task.get("b", 0)) == bid:
			n += 1
	return n

func _avail_out_total(b: Dictionary) -> int:
	var n := 0
	for r in Defs.RES_COUNT:
		n += b.out[r] - b.out_res[r]
	return n

## Haul from a building's output to storage. False if nothing to take or no room.
## QA-1: only what storage has room for (room_for: food keeps its room), food first, and a
## partial load when only part fits.
func _haul_out(a: Dictionary, b: Dictionary, min_n: int) -> bool:
	var best_r := -1
	var best_n := 0
	var op := claim_op(b)   # v0.2.3 outposts (lane out-colony): a claim's output goes to its outpost's store,
	if op > 0:              # carried by the building's own workers only
		return _haul_out_op(a, b, op, min_n)
	var room_food := room_for(R.FOOD)
	var room_other := room_for(R.LOGS)
	for r in Defs.RES_COUNT:
		var n: int = mini(b.out[r] - b.out_res[r], room_food if is_food(r) else room_other)
		if n <= 0:
			continue
		if best_r < 0 or (is_food(r) and not is_food(best_r)) or (is_food(r) == is_food(best_r) and n > best_n):
			best_r = r
			best_n = n
	var n := mini(Levels.trip(b), best_n)   # LV-B2: x the building's LOAD
	if best_r < 0 or n < min_n:
		return false
	b.out_res[best_r] += n
	storage_incoming += n
	a.task = {"k": "haul", "s": "src", "from": b.id, "to": 0, "r": best_r, "n": n}
	return true

## v0.2.3 outposts (lane out-colony): _haul_out for a gatherer in a claim: its own worker carries the biggest pile
## (food first) to outpost `op`'s store, as much as the store has room for. False for anyone else, or no room.
func _haul_out_op(a: Dictionary, b: Dictionary, op: int, min_n: int) -> bool:
	if int(a.b) != int(b.id):
		return false
	var room := Outp.store_room(self, op)
	var best_r := -1
	var best_n := 0
	for r in Defs.RES_COUNT:
		var n: int = mini(b.out[r] - b.out_res[r], room)
		if n <= 0:
			continue
		if best_r < 0 or (is_food(r) and not is_food(best_r)) or (is_food(r) == is_food(best_r) and n > best_n):
			best_r = r
			best_n = n
	var n := mini(Levels.trip(b), best_n)
	if best_r < 0 or n < min_n:
		return false
	b.out_res[best_r] += n
	a.task = {"k": "haul", "s": "src", "from": b.id, "to": op, "r": best_r, "n": n, "ost": op}
	return true

## Haul a resource from storage into a building's input (a recipe building's raw goods).
func _haul_in(a: Dictionary, b: Dictionary, r: int) -> bool:
	var space: int = Automation.in_cap(b) - b.inp[r] - b.inp_inc[r]
	var avail: int = stock[r] - stock_reserved[r]
	if cit_host != null:
		avail = mini(avail, cit_host.avail_for(b, r))   # citizens: recipe input from the owner's share
	var n := mini(Levels.trip(b), mini(space, avail))
	if n <= 0 or (space < 2 and b.inp[r] > 0 and int(b.inp[r]) + int(b.inp_inc[r]) >= Automation.batch_need(b)):
		return false                       # rel-fix: the last one a batch is short of is never too small a carry
	stock_reserved[r] += n
	b.inp_inc[r] += n
	a.task = {"k": "haul", "s": "src", "from": 0, "to": b.id, "r": r, "n": n}
	return true

## QA-2: a gatherer whose radius holds nothing left to gather, not even regrowing stumps or bushes
## (a quarry's rock never comes back), says so once: "dry" marks it until something is found again.
## Called only when a worker found nothing (at most once per 3 s per worker).
## rock-path: one of the town's quarries that still counts rock, but every walk to it failed, is marked too (DRY_FAR).
## tick-730: `some` = the caller knows that it still counts some.
func _check_exhausted(b: Dictionary, some := false) -> void:
	if int(b.get("dry", 0)) != 0:
		return
	if some or _gather_tiles_at(b) > 0:
		if _town_quarry(b) and _all_skipped(b):
			_rock_far(b)
		return
	b["dry"] = 2 if gather_count(b.kind, b.x, b.y, false) > 0 else 1   # simfix4: 2 = some is left, but nobody can walk to it
	if b.kind != "quarry":
		_dry_line(b, ": build a new one elsewhere.")
		return
	if not rock.has("say"):          # stone-dry: a quarry's line waits for the look at the rock (a second or two)
		rock["say"] = []
	rock.say.append([int(b.id), 0])
	_look_next()

# --- rock-path: rock a quarry counts but its crew can't walk to -----------------------------------------------------
# The count joins ground over a wider area than one walk is searched in, so a way round a lake can be counted and never
# found. Kept on the building (saved and hashed with it): dry = DRY_FAR, and noway = [tick of the last try, walkable
# tiles in its range then]. noway stays until the quarry cuts stone: while it is there the line was said.

const DRY_FAR := 3
const FAR_LINE := "Colonists can't get to the rest of the rock from here. Build a quarry closer to it."

## A finished quarry the town itself staffs (no family's, company's or held one).
func _town_quarry(b: Dictionary) -> bool:
	return b.kind == "quarry" and b.done and not b.has("eo") and not b.has("held") \
			and (cit_host == null or int(b.get("own", 0)) == 0)

## The tiles _gather_tiles_at counts, in ring order, without those in `skip`; stops at `most`.
func _gather_spots(b: Dictionary, skip: Dictionary, most: int) -> Array:
	var d := def(b.kind)
	var r := int(d.radius)
	var sz: Vector2i = d.size
	var c := Vector2i(posmod(int(b.x) + sz.x / 2, Defs.WORLD_W), int(b.y) + sz.y / 2)
	var reach := _gather_reach(b.kind, b.x, b.y)
	var w2 := 2 * r + 1
	var rings := _rings(r)
	var out: Array = []
	for j: int in _gather_cands(2 * int(b.id) + 1, c, r, _gather_tab(b.kind, true)):
		var off: Vector2i = rings[j]
		if reach[(off.y + r) * w2 + off.x + r] == 1 and not skip.has(Defs.tkey(c.x + off.x, c.y + off.y)):
			out.append(Vector2i(posmod(c.x + off.x, Defs.WORLD_W), c.y + off.y))
			if out.size() >= most:
				break
	return out

## Every tile it counts is on its skip list now (as _find_gather reads the list).
func _all_skipped(b: Dictionary) -> bool:
	if b.skip.is_empty():
		return false
	var mark := -world_mark()
	var skip := {}
	for e in b.skip:
		if e[1] > tick or e[1] == mark:
			skip[e[0]] = true
	return not skip.is_empty() and _gather_spots(b, skip, 1).is_empty()

func _rock_far(b: Dictionary) -> void:
	b["dry"] = DRY_FAR
	if not b.has("noway"):
		_event(FAR_LINE)
	b["noway"] = [tick, _open_ground(b)]

## Walkable tiles in the square a quarry gathers in.
func _open_ground(b: Dictionary) -> int:
	var c := center(b)
	var r := int(def(b.kind).radius)
	var n := 0
	for y in range(c.y - r, c.y + r + 1):
		for x in range(c.x - r, c.x + r + 1):
			if world.passable(x, y):
				n += 1
	return n

## A quarry marked DRY_FAR gets one new try a day, or at once when more ground in its range can be walked on (a cleared
## tile, a bridge). A try is one search from the quarry to any of its rock; the crew comes back only if it finds a way.
## New buildings elsewhere empty the skip list but are no reason for a try, or the crew would come and go with each one.
func _try_rock(b: Dictionary) -> void:
	var e: Array = b.noway
	var open := _open_ground(b)
	var more := open > int(e[1])
	e[1] = open
	if not more and tick - int(e[0]) < Defs.DAY_TICKS:
		return
	e[0] = tick
	var spots := _gather_spots(b, {}, 1 << 30)
	var goals := {}
	for p: Vector2i in spots:
		goals.merge(_tile_goals(p, false))
	var from: Array = _ring_goals(b).keys()
	if goals.is_empty() or from.is_empty():
		return
	from.sort()
	var day := tick / Defs.DAY_TICKS         # another side of the quarry and another rock each day
	var at: int = from[day % from.size()]
	var path = Pathfind.find(world, Defs.key_tile(at), goals, spots[day % spots.size()])
	if path == null or not _way_home(Defs.key_tile(at if path.is_empty() else int(path[0]))):
		return                               # no way there, or none back (rock-home)
	b.erase("dry")
	b.skip.clear()

# --- rock-home: no walk to rock the stone can't be carried home from ---------------------------------------------------
# A crew on the far bank of a river reached its rock, cut it and then stood there for days with stone no store took.

## The walk a (task gather, "go") is about to start: false = a town quarry's, and from its end nobody gets home.
func _rock_home(a: Dictionary, path: Array) -> bool:
	var q = building(int(a.task.b))
	if q == null or not _town_quarry(q):
		return true
	return _way_home(_agent_tile(a) if path.is_empty() else Defs.key_tile(int(path[0])))   # (paths are kept goal first)

## One search from tile `at` to the store a hauler would pick now for stone lying there (Hauling.start_haul, _go).
## True without a store, or when a crew boat carries this haul. Reads only.
func _way_home(at: Vector2i) -> bool:
	var ops := op_count() > 0
	var b = building(claim_op_at(at)) if ops else null
	if b == null and port_host != null and port_host.transport != null and not port_host.transport.ports.is_empty():
		var port: int = port_host.transport.haul_target(port_host, pid, at, R.STONE, store_dist(at))
		b = building(int(port_host.transport.port(port).get("bid", 0))) if port != 0 else null
	if b == null or not b.done or _skip_unreachable(b):
		b = _nearest_storage({"x": at.x * Defs.SUB, "y": at.y * Defs.SUB})
	if b == null or (ops and CrewSail.isle_of_b(self, b) != CrewSail._isle_at(self, at)):
		return true
	var fw := _far_weight(at, center(b)) if ops else 1
	# Not taken from _paths_left: that would delay other walks in towns where nothing is refused. At most one per paid walk.
	return Pathfind.find(world, at, _ring_goals(b), center(b), Pathfind.MAX_EXPAND * fw) != null

# --- coal-way: goods that run out near home -------------------------------------------------------------------------

## Goods whose rock or deposits never come back: what digs them, the word for them, and, for goods in deposits, the kind of
## deposit and the units left near home at which the town is warned. Stone's rock lies in single tiles and is looked for
## by _tick_rock; every good with a "dep" goes through _tick_ways, one look at a time. The words are shared.
## Iron ore's 200 = ten days at 20 a day: what the mines of three 100-day towns dug a day while they worked (14 to 20).
const WAYS := {
	R.STONE: {"kind": "quarry", "what": "rock"},
	R.COAL: {"kind": "mine", "what": "coal", "dep": Defs.Deposit.COAL, "low": 600},
	R.IRON_ORE: {"kind": "mine", "what": "iron ore", "dep": Defs.Deposit.IRON, "low": 200},
}
const WAY_NEAR := 0          # a look at the deposits at home, then in the land of the town's outposts
const WAY_OUT := 1           # a look for a seen deposit farther out that an outpost could take in
const WAY_CELLS := 8         # deposit cells a tick looks into
const WAY_EDGE := 2          # a look for land nobody has seen yet, once no such deposit is left (_edge_tick)
const WAY_REACH := 36        # tiles from an outpost to the mine at most: the whole deposit lies in its land then

## What the town knows of good r running out ({}: enough of it, nothing to say).
func _way_note(r: int) -> Dictionary:
	return rock if r == R.STONE else ways.get(WAYS[r].what, {})

## The next step to more of good r, once home runs out of it: as the events and the HUD say it ("" = nothing to add).
func way_out(r: int) -> String:
	var k: String = WAYS[r].kind
	var what: String = WAYS[r].what
	var n := _way_note(r)
	var idle := {} if n.is_empty() else _way_idle(r)
	if not idle.is_empty():
		return _way_empty(idle)
	if n.has("dep"):                             # a place for a mine is known
		if _dug(k).has(int(n.dep)):
			return ""                            # taken since: the next look says what then
		if int(n.op) == 0:
			return "build a %s on the %s %s" % [k, what, _from_home(int(n.x), int(n.y))]
	if n.has("dep") or (r == R.STONE and _op_free()):
		return "build a %s at your outpost" % k
	if n.has("ok") or (r != R.STONE and n.has("look") and not n.has("out")):
		return ""                                # an outpost's mine still digs, or the first look isn't over
	if n.has("dark"):                            # lane way-words: there is some near home, on land nobody has seen
		return "explore to find %s near home" % what
	if Outp.at_cap(self):
		var spent := _op_spent()
		var most := "your %d outposts are the most for now" % op_count()
		if spent == 0:
			return most
		var at := center(building(spent))
		return most + ": give up the one " + _from_home(at.x, at.y)
	match int(n.get("out", -1)):                 # -1: not looked yet (an old save)
		0:
			if n.has("all"):
				return _way_none(r)
			if n.has("ex"):                      # lane way-words: where the land nobody has seen begins
				return "explore %s to find %s, then build an outpost and a %s there" % [_way_edge(n), what, k]
			return "explore to find %s farther out, then build an outpost and a %s there" % [what, k]
		1:
			return "build an outpost at %s and a %s there" % [_way_seen(r), k]
	return "build an outpost at %s farther away and a %s there" % [what, k]

## Lane way-words: a finished mine (stone: quarry) of the town's on an outpost's land that has some of good r left and
## nobody at work ({} = none), so no other one is named while it stands empty. Not one that burns or is out of reach.
func _way_idle(r: int) -> Dictionary:
	var k: String = WAYS[r].kind
	for b in buildings:
		if b.kind != k or not b.done or int(b.workers) > 0 or int(b.get("own", 0)) != 0 or b.has("eo"):
			continue
		if WAYS[r].has("dep"):
			var d := int(b.get("dep", -1))
			if d < 0 or int(world.deposit(d).kind) != int(WAYS[r].dep) or deposit_left(d) <= 0:
				continue
		elif int(b.get("dry", 0)) != 0:
			continue
		if int(b.get("fire", 0)) <= 0 and not _skip_unreachable(b) and claim_op(b) > 0:
			return b
	return {}

## Why nobody works there, as the building's own panel says it (its first words), in one short line. With crew to spare it
## asks for a hand (the staffing pass serves the other empty buildings first, maybe). The crew kept free for a site or a
## home never comes by itself, and the site may wait for just this good: so not "a building first", as the panel says.
func _way_empty(b: Dictionary) -> String:
	var line := "your outpost's %s has no workers" % b.kind
	var why := "put some in it"
	if cit != null and cit_host != null:
		if int(cit_host.held.get(int(b.id), 1)) <= 0:
			why = "you set it to 0"
		elif cit.crew_ids().is_empty():
			why = "the town has no crew"
		else:
			var said: String = cit_host.pub_staff_why(int(b.id))
			for at: String in [".", ";", ":"]:
				said = said.get_slice(at, 0)
			if said.begins_with("Free crew"):
				why = "free crew are kept for building"
			elif said.begins_with(def(b.kind).name + " needs "):   # small-10: the name stands before it, "School" is enough
				why = "it" + said.trim_prefix(def(b.kind).name).trim_suffix(" credentials")
			elif said != "":
				why = said[0].to_lower() + said.substr(1)
	return line if line.length() + why.length() > 73 else line + ": " + why

## Good r is dug out as far as the town looks, and all of that land is seen: who sells it, if anybody does.
func _way_none(r: int) -> String:
	var none := "no more %s is in reach" % WAYS[r].what
	var good := "stone" if r == R.STONE else "it"
	var from := int(_way_note(r).get("buy", 0))
	var me = port_host.player(pid) if port_host != null and from > 0 else null
	if me != null and me.trade != null:
		return none + ": trade with %s for %s" % [me.trade.civ_name(port_host, from - 1), good]
	return none + (": trade with another player for %s" % good if from < 0 else "")

## Who the town can get good r from: the id + 1 of the first civilization its traders reach that has some to sell now,
## else -1 = another player, 0 = nobody.
func _way_seller(r: int) -> int:
	var me = port_host.player(pid) if port_host != null else null
	if me == null:
		return 0
	if me.trade != null:
		for cid: int in me.trade.met_ids():
			if me.trade.in_reach(cid) and me.trade.offers(port_host, cid).has(r):
				return cid + 1
	for q in port_host.players:
		if q.colony != null and q.colony != self and not bool(q.defeated):
			return -1
	return 0

## A finished outpost with nothing left to dig and nothing else at work on its land (0 = none): the one to give up when
## the town may not have more of them.
func _op_spent() -> int:
	var busy := {}
	var mined := {}
	for b in buildings:
		var op := claim_op(b)
		if op == 0 or int(def(b.kind).get("cap", 0)) == 0:
			continue
		if b.kind == "mine" and b.done and int(b.get("dep", -1)) >= 0 and deposit_left(int(b.dep)) <= 0:
			mined[op] = true
		elif b.kind != "quarry" or int(b.get("dry", 0)) == 0 or int(b.dry) == DRY_FAR:
			busy[op] = true
	for w in ways.values():
		busy[int(w.get("op", 0))] = true         # a place for a mine is known there
	for e in Outp.claims_of(self):
		var id := int(e.bid)
		if e.done and not busy.has(id) and (_op_bare(id) or (mined.has(id) and not rock.has("low"))) and not building(id).has("held"):
			return id
	return 0

## Where the goods farther out are that the town may go to: "the rock 96 tiles south-east".
func _way_seen(r: int) -> String:
	var n := _way_note(r)
	if not n.has("ox"):
		return "the %s seen farther out" % WAYS[r].what
	return "the %s %s" % [WAYS[r].what, _from_home(int(n.ox), int(n.oy))]

func _from_home(x: int, y: int) -> String:
	return "%d tiles %s" % [Defs.tile_dist(Vector2i(x, y), home), RaidWords.way([x, y], [home.x, home.y])]

## The direction of the unseen land that the last look found a way to (_edge_tick): "south-east".
func _way_edge(n: Dictionary) -> String:
	return RaidWords.way([int(n.ex), int(n.ey)], [home.x, home.y])

func _way_line(r: int) -> String:
	var w := way_out(r)
	if w == "":
		return ""
	return w[0].to_upper() + w.substr(1) + "." + ("" if _way_note(r).has("dep") or _way_note(r).has("all") or _way_note(r).has("dark") else _op_lock())

## The next step for the card of a building that good r is missing from: _way_line, or, where home has enough of it and so
## no note, the mine nobody has built yet ("" = nothing to add). Reads only; the HUD asks while such a card is open.
func way_card(r: int) -> String:
	var w := "" if _way_note(r).is_empty() else _way_line(r)
	if w != "" or not WAYS[r].has("dep"):
		return w
	var k: String = WAYS[r].kind
	if not tech.kind_unlocked(k):
		return "Research %s first." % tech.name_of(String(def(k).get("tech", "")))
	var at := _way_place(r)
	if at == 2:
		return "Explore to find %s near home." % WAYS[r].what
	return "Build a %s at the %s near home." % [k, WAYS[r].what] if at == 1 else ""

func _way_undug(r: int) -> bool:
	return _way_place(r) > 0

## Good r lies near home where a mine can be built, and no mine of the town (a site counts) has any of it left to dig:
## 1 = on land the town has seen, 2 = only on land nobody has seen, 0 = no.
func _way_place(r: int) -> int:
	var k: String = WAYS[r].kind
	var on := _dug(k)
	for id: int in on:
		if id >= 0 and int(world.deposit(id).kind) == int(WAYS[r].dep) and deposit_left(id) > 0:
			return 0
	var found := 0
	var size: Vector2i = def(k).size
	var rad := Defs.COLONY_RADIUS
	for d in world.deposits_in_rect(home.x - rad, home.y - rad, 2 * rad + 1, 2 * rad + 1):
		if int(d.kind) != int(WAYS[r].dep) or deposit_left(int(d.id)) <= 0:
			continue
		var tries := 2                           # full checks a deposit: cut off at two places = cut off
		for i in d.tiles.size() * 4:
			var p := _way_foot(d, i)
			if tries == 0 or not _way_clear(p, size):
				continue
			tries -= 1
			if placement_error(k, p.x, p.y) == "" and Industry.mine_deposit(self, p.x, p.y, size, 1 << int(d.kind)) == int(d.id):
				if _way_seen_at(p, size):
					return 1
				found = 2
	return found

## Lane way-words: the town has seen all the ground of a building of this size at p.
func _way_seen_at(p: Vector2i, size: Vector2i) -> bool:
	var ex = _explore()
	if ex == null:
		return true
	for i in size.x * size.y:
		if not ex.is_explored(posmod(p.x + i % size.x, Defs.WORLD_W), p.y + i / size.x):
			return false
	return true

## Nothing but open ground near home under a building of this size at p (the cheap half of placement_error).
func _way_clear(p: Vector2i, size: Vector2i) -> bool:
	for oy in size.y:
		for ox in size.x:
			var x := posmod(p.x + ox, Defs.WORLD_W)
			if not world.passable(x, p.y + oy) or Defs.tile_dist(Vector2i(x, p.y + oy), home) > Defs.COLONY_RADIUS:
				return false
	return true

## The deposits the town's mines (sites too) stand on, each with its mine.
func _dug(kind: String) -> Dictionary:
	var on := {}
	for b in buildings:
		if b.kind == kind:
			on[int(b.get("dep", -1))] = b
	return on

## A mine dug the last of good `ore` out of its deposit. Its line waits for the look that finds the next step.
func deposit_ended(ore: int) -> void:
	if endless() or not WAYS.has(ore):
		_event("A deposit is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund), then build on another deposit.")
		return
	var n := _way_note(ore)
	n["say"] = 1
	_way_start(ore, n)

func _way_start(r: int, n: Dictionary) -> void:
	n["look"] = [WAY_NEAR, 0, 0, 0, 0, 0]
	ways[WAYS[r].what] = n

## Outposts begun and finished: another number, and the answer may be another too.
func _ops_now() -> int:
	var n := op_count() * 64
	if n > 0:
		for e in Outp.claims_of(self):
			n += int(e.done)
	return n

## Once a second, and a town's turn comes once an hour: the deposits near home are looked at once a day, and sooner when a
## town that runs low lost the place it knew or has another outpost. A look is only started here (_tick_way goes on).
func _tick_ways() -> void:
	if endless() or tick / 30 % 25 != (pid + 12) % 25:
		return
	var daily := tick / 750 % 24 == pid % 24
	for r: int in WAYS:
		var k: String = WAYS[r].kind
		var n := _way_note(r)
		if not WAYS[r].has("dep") or n.has("look") or not tech.kind_unlocked(k):
			continue
		if daily or (n.has("low") and (int(n.ops) != _ops_now()
				or (n.has("dep") and (_dug(k).has(int(n.dep)) or placement_error(k, int(n.x), int(n.y)) != "")))):
			_way_start(r, n)

## One tick of the look under way for the first good that has one; one town a tick, as _tick_look.
func _tick_way() -> void:
	for r: int in WAYS:
		var n := _way_note(r)
		if not WAYS[r].has("dep") or not n.has("look"):
			continue
		var l: Array = n.look
		if int(l[0]) == WAY_EDGE:
			if int(l[3]) > 1 or _my_turn():
				var e := _edge_tick(l)
				if e > 0:
					_way_all(r, n, e, l)
					_way_answer(r, n)
		elif int(l[0]) == WAY_OUT and int(l[2]) > 1:
			l[2] = int(l[2]) - 1
			_ahead_mine(r, Vector2i(int(l[4]), int(l[5])), int(l[2]))
		elif _my_turn():
			if _way_near(r, n, l) if int(l[0]) == WAY_NEAR else _way_far(r, n, l):
				_way_answer(r, n)
		return

## The deposit of good r in cell (cx, cy), {} if there is none or nothing is left in it.
func _way_dep(r: int, cx: int, cy: int) -> Dictionary:
	var c := Defs.DEPOSIT_CELL
	for d in world.deposits_in_rect(cx * c, cy * c, c, c):
		if int(d.kind) == int(WAYS[r].dep) and deposit_left(int(d.id)) > 0:
			return d
	return {}

## The i-th place for a mine that touches deposit d (four a tile).
static func _way_foot(d: Dictionary, i: int) -> Vector2i:
	var t: Vector2i = d.tiles[i / 4]
	return Vector2i(posmod(t.x - i % 2, Defs.WORLD_W), t.y - i / 2 % 2)

## One tick of the look near home; true = the answer is there. look = [WAY_NEAR, land looked at (0 = home, else the
## outpost's id), cell, place tried next, units found near home, units under the mines of outposts], and once a place for a
## mine is found: its deposit, outpost, x, y. A deposit counts when a mine of the town stands on it or one can be built there,
## so one that nobody can walk to doesn't.
func _way_near(r: int, n: Dictionary, l: Array) -> bool:
	var k: String = WAYS[r].kind
	var size: Vector2i = def(k).size
	var on := _dug(k)
	var o = building(int(l[1])) if int(l[1]) > 0 else null
	var tries := LOOK_TRIES
	if int(l[1]) == 0 and int(l[2]) == 0 and int(l[3]) == 0:
		n.erase("dim")
	if int(l[1]) == 0 or o != null:
		var at := center(o) if o != null else home
		var rad := Defs.OUTPOST_R if o != null else Defs.COLONY_RADIUS
		var c := Defs.DEPOSIT_CELL
		var x0 := (at.x + Defs.WORLD_W - rad) / c
		var y0 := maxi(0, at.y - rad) / c
		var nx := (at.x + Defs.WORLD_W + rad) / c - x0 + 1
		var cells := nx * (mini(Defs.WORLD_H - 1, at.y + rad) / c - y0 + 1)
		for step in WAY_CELLS:
			if int(l[2]) >= cells:
				break
			var d := _way_dep(r, x0 + int(l[2]) % nx, y0 + int(l[2]) / nx)
			if not d.is_empty():
				var units := deposit_left(int(d.id))
				if on.has(int(d.id)):
					var b: Dictionary = on[int(d.id)]
					if o == null:
						l[4] += units
					elif Defs.tile_dist(Vector2i(int(b.x), int(b.y)), home) > Defs.COLONY_RADIUS:
						l[5] += units            # an outpost's land may reach over a mine at home
				elif o == null or l.size() == 6:
					var feet: int = d.tiles.size() * 4       # lane way-words: the places he has seen, then the others
					while int(l[3]) < 2 * feet:
						var p := _way_foot(d, int(l[3]) % feet)
						var seen: bool = int(l[3]) < feet
						if _way_seen_at(p, size) != seen:
							l[3] = int(l[3]) + 1
							continue
						if tries == 0:
							return false
						tries -= 1
						l[3] = int(l[3]) + 1
						if placement_error(k, p.x, p.y) == "" and Industry.mine_deposit(self, p.x, p.y, size, 1 << int(d.kind)) == int(d.id):
							if o == null:
								l[4] += units
							if not seen:
								if o == null:
									n["dim"] = 1
							elif l.size() == 6:
								l.append_array([int(d.id), int(l[1]), p.x, p.y])
							break
			l[2] = int(l[2]) + 1
			l[3] = 0
		if int(l[2]) < cells:
			return false
	var low := int(l[4]) < int(WAYS[r].low)
	if l.size() == 6 and (low or n.has("say")):
		var next := 0                            # the outposts, by their ids
		for e in Outp.claims_of(self):
			if e.done and int(e.bid) > int(l[1]) and (next == 0 or int(e.bid) < next):
				next = int(e.bid)
		if next > 0:
			l[1] = next
			l[2] = 0
			l[3] = 0
			return false
	if low:
		n["low"] = 1
		n["left"] = int(l[4])
		n["ops"] = _ops_now()
	else:
		n.erase("low")
		n.erase("told")
		if not n.has("say"):
			return true
	var dim := n.has("dim")
	for k2 in ["ok", "dep", "op", "x", "y", "dark", "dim"]:
		n.erase(k2)
	if l.size() > 6:
		for k2 in ["out", "ox", "oy"]:
			n.erase(k2)
		n["dep"] = l[6]
		n["op"] = l[7]
		n["x"] = l[8]
		n["y"] = l[9]
		return true
	if int(l[5]) > 0 and not n.has("say"):
		n["ok"] = 1
		return true
	if dim:
		for k2 in ["out", "ox", "oy"]:
			n.erase(k2)
		n["dark"] = 1
		return true
	if Outp.at_cap(self) or _explore() == null:
		return true
	n["look"] = [WAY_OUT, 0, 0, -1, 0, 0]
	return false

# --- way-out: only a place the town can really use is named, and one that lasts if it can be had -------------------------

const OUT_PLACES := 3        # places a look farther out compares
const OUT_ON := 48           # tiles farther than the first one it goes for a better one
const OUT_LASTS := 3 * ROCK_LOW   # stone in the land of an outpost that ends the look at once
const EDGE_BLOCKS := 4       # blocks a tick looks over for land nobody has seen
const EDGE_TRIES := 24       # blocks nobody gets to before that look gives up (and says nothing new)

## Would a site of size s at p be reached? The rule that judges it once it is placed (place_checked): a walk from the
## supply crate within that search's budget, or across the water a boat from the town's own port. One search a tick at most
## over all goods and towns (_my_turn). Not taken from _paths_left: a line of advice must never change how people walk.
func _site_way(p: Vector2i, s: Vector2i) -> bool:
	var b := {"x": p.x, "y": p.y, "w": s.x, "h": s.y}
	if _cut_off(p.x, p.y, s):
		return not CrewSail._find(self, b).is_empty()
	if buildings.is_empty():
		return true
	for k in _ring_goals(buildings[0]):
		var start := Defs.key_tile(k)
		var fw := _far_weight(start, center(b))
		var goals := _ring_goals(b)
		if world.way_ahead != null:              # the same answer, worked out in the ticks before
			var known: int = world.way_ahead.answer(world, start, goals, center(b), Pathfind.MAX_EXPAND * fw)
			if known >= 0:
				return known == 1
		return Pathfind.find(world, start, goals, center(b), Pathfind.MAX_EXPAND * fw, false, false) != null
	return true

## A look will ask in `left` ticks whether one gets to a site of size s at p (_site_way): its ground is made ready, a chunk
## a tick, and then the way is worked out in pieces (_ahead_work). The question as it stands (WayAhead.Job; null = it has none).
## Read-only and kept outside the save and the hash: it only makes the answer cheap.
func _ahead_way(p: Vector2i, s: Vector2i, left: int):
	if buildings.is_empty():
		return null
	if world.way_ahead == null:
		world.way_ahead = WayAhead.new()
	var b := {"x": p.x, "y": p.y, "w": s.x, "h": s.y}
	for k in _ring_goals(buildings[0]):
		var start := Defs.key_tile(k)
		var goals := _ring_goals(b)
		if goals.is_empty():
			break
		var j = world.way_ahead.want(start, goals, center(b), Pathfind.MAX_EXPAND * _far_weight(start, center(b)), tick + left, tick)
		world.way_ahead.ready(world, j, goals, tick)
		return j
	return null

## The tick's piece of work, for whichever town's question is asked soonest.
func _ahead_work() -> void:
	if world.way_ahead != null and world.way_ahead.busy(world, tick) and _ahead_turn(1):
		world.way_ahead.work(world, tick)

## May this town do the tick's one thing ahead? kind 0 = a question asked ahead, 1 = a piece of a search. While both kinds
## wait they take turns: the searches of the first towns must not keep the later towns from asking at all.
func _ahead_turn(kind := 0) -> bool:
	var h = port_host
	if h == null:
		return true
	if h.ahead_tick == tick or (h.ahead_kind == kind and h.ahead_want[1 - kind] == tick - 1):
		h.ahead_want[kind] = tick
		return false
	h.ahead_tick = tick
	h.ahead_kind = kind
	return true

const ROCK_READY := 13 + LOOK_TRIES   # _ahead_rock's last step

## The wait of the look for rock farther out: whatever its next ticks will ask about a place at p is asked ahead, one thing
## a tick over all towns, so that the answers (_reach_memo, world.way_ahead) are there: may it stand there with stone to
## work, does one get there, has a quarry a place beside it, which of its land do its people get to; and where the look
## (l, at place i of block k) goes on after that, a refused place's ground first. Read-only, and those ticks ask it all
## again: what changed since is worked out then, as in a computer that has nothing here.
func _ahead_rock(p: Vector2i, s: Vector2i, left: int, ex, l: Array, k0: int, i0: int) -> void:
	if buildings.is_empty():
		return
	if world.way_ahead == null:
		world.way_ahead = WayAhead.new()
	var wa = world.way_ahead
	var e: Array = wa.ops.get([pid, R.STONE], [])
	if e.is_empty() or e[0] != p.x or e[1] != p.y or left > e[5]:   # (left > : a new wait for the same place)
		e = [p.x, p.y, 0, WayAhead._stamp(world), tick, left, -1]
		wa.ops[[pid, R.STONE]] = e
	e[5] = left
	var goals := _ring_goals({"x": p.x, "y": p.y, "w": s.x, "h": s.y})
	if goals.is_empty():
		return
	var at: int = e[2]
	if at == ROCK_READY:                     # all is ready: again if somebody built
		if tick - e[4] >= WayAhead.REWARM and e[3] != WayAhead._stamp(world):
			e[2] = 0
			e[3] = WayAhead._stamp(world)
			e[4] = tick
			e[6] = -1
		_ahead_work()
	elif at == 0:                            # the ground on the way there
		for k in _ring_goals(buildings[0]):
			if wa.warm(world, Defs.key_tile(k), goals, tick):
				return
			break
		e[2] = 1
	elif at == 3:                            # the way
		if not _cut_off(p.x, p.y, s):
			var j = _ahead_way(p, s, left - (ROCK_READY - 3))   # (the steps after it take a tick each)
			if j != null and j.state == WayAhead.OPEN:
				_ahead_work()
				return
			if j != null and j.state == WayAhead.NO:
				e[2] = 12
				e[6] = 512
				return
		e[2] = 4
	elif at == 4:                            # the ground of its land
		var r := Defs.OUTPOST_R
		if not wa.warm(world, Defs.key_tile(goals.keys()[0]), {Defs.tkey(p.x - r, p.y - r): true,
				Defs.tkey(p.x + r + 1, p.y + r + 1): true}, tick):
			e[2] = 5
	elif _ahead_turn():
		e[2] = at + 1
		if at == 1:
			if _out_error(p) != "" or (_cut_off(p.x, p.y, s) and CrewSail.home_ports(self).is_empty()):
				e[2] = 12                    # refused without a search
				e[6] = 256 if _cut_off(p.x, p.y, s) else 0
		elif at == 2:
			if _out_stone(p, ex) < OUT_STONE:
				e[2] = 12
				e[6] = 256 if _cut_off(p.x, p.y, s) else 0
		elif at < 8:
			if not _quarry_beside(p, ex, at - 5):
				e[2] = 8
		elif at < 12:
			if at == 8 and not _quarry_beside(p, ex):
				e[2] = 12
				e[6] = 0
				return
			_land_reach(p, at - 8)
			if at == 11:
				e[2] = 13                    # taken: the look goes on with the next block
		elif at == 12:                       # refused: the rest of its block, but not the same ground
			var b := LOOK_PLACE_B
			var q := int(def("quarry").radius)
			var bi := _out_blocks()[k0]
			var nb := 2 * OUT_R / b
			_area_reach(p, 4, Rect2i(home.x / b * b - OUT_R + bi % nb * b + 1 - q, home.y / b * b - OUT_R + bi / nb * b + 1 - q, b + 2 * q, b + 2 * q))
		else:                                # one full check more each time
			var to := l.duplicate()
			to[3] = 0
			if e[6] >= 0:
				to.append(i0 + e[6])
			_out_next(to, k0, i0 + 1 if e[6] >= 0 else 256, ex, at - 12)
			if to[3] != 0:
				e[2] = ROCK_READY

## The same for a mine at m, and beside it for the place for an outpost the look will come to (_way_far): the first one
## that may stand there, and after a refused one the next. A wrong guess only costs the whole search later.
func _ahead_mine(r: int, m: Vector2i, left: int) -> void:
	var size: Vector2i = def(WAYS[r].kind).size
	var os: Vector2i = Defs.bdef(Outp.KIND).size
	var known := buildings.is_empty() or _cut_known(m.x, m.y, size)
	if known and _cut_off(m.x, m.y, size):       # the look asks that first, and goes on
		if world.way_ahead != null:
			world.way_ahead.forget(center({"x": m.x, "y": m.y, "w": size.x, "h": size.y}))
		_ahead_work()
		return
	var j = _ahead_way(m, size, left * 3 / 4)     # (the way to the outpost's place comes after it)
	if j == null:
		return
	if not known:
		if world.way_ahead.warmed != tick and _ahead_turn():   # its ground is ready
			_cut_off(m.x, m.y, size)
		else:
			_ahead_work()                        # (the searches' turn)
		return
	var ops: Dictionary = world.way_ahead.ops
	var e: Array = ops.get([pid, r], [])
	if e.is_empty() or e[0] != m.x or e[1] != m.y or left > e[6] or e[7] != j.again:   # another mine, a new wait, other ground
		e = [m.x, m.y, 0, -1, 0, false, left, j.again]
		ops[[pid, r]] = e
	e[6] = left
	if j.state == WayAhead.NO or j.ready < 0 or e[4] >= OUT_PLACES or (e[3] < 0 and e[2] >= 144):
		_ahead_work()
		return
	if e[3] >= 0:
		var o = _ahead_way(_way_op(m, e[3]), os, left)
		if o != null and o.state == WayAhead.NO:
			e[3] = -1
			e[4] += 1
		_ahead_work()
		return
	if world.way_ahead.warmed == tick:
		return
	if not _ahead_turn():
		_ahead_work()                            # (the searches' turn)
		return
	for step in LOOK_TRIES:
		if e[2] >= 144:
			return
		var p := _way_op(m, e[2])
		if not e[5]:
			e[5] = _op_near(p, m) and _out_error(p) == ""
			if e[5]:
				return                           # its other questions in a tick of their own
			e[2] += 1
			continue
		e[5] = false
		e[2] += 1
		if Outp.site_reach_error(self, Outp.KIND, p.x, p.y, os) == "":
			if not _cut_off(p.x, p.y, os):
				e[3] = e[2] - 1
			elif CrewSail.home_ports(self).is_empty():
				e[4] += 1                        # refused without a search
			else:
				e[4] = OUT_PLACES                # a boat's way: nothing to work out ahead
		return

## One more place the look farther out may name, with what there is to dig; true = enough to look no further.
## note.best = [x, y, units] of each.
func _out_found(n: Dictionary, x: int, y: int, units: int, enough: int) -> bool:
	var best: Array = n.get("best", [])
	best.append_array([x, y, units])
	n["best"] = best
	return units >= enough

## It has places enough, or q lies too far behind the first of them.
func _out_past(n: Dictionary, q: Vector2i) -> bool:
	var best: Array = n.get("best", [])
	return best.size() >= 3 * OUT_PLACES or (not best.is_empty()
			and Defs.tile_dist(q, home) > Defs.tile_dist(Vector2i(int(best[0]), int(best[1])), home) + OUT_ON)

## The look is over: the place with the most to dig is the answer (as much: the nearer). false = there is none.
func _out_named(n: Dictionary) -> bool:
	var best: Array = n.get("best", [])
	var at := -1
	for i in range(0, best.size(), 3):
		if at < 0 or int(best[i + 2]) > int(best[at + 2]):
			at = i
	n.erase("best")
	n["out"] = int(at >= 0)
	for k in ["ox", "oy"] if at < 0 else ["all", "buy"]:
		n.erase(k)
	if at >= 0:
		n["ox"] = int(best[at])
		n["oy"] = int(best[at + 1])
	return at >= 0

## The place the town named is refused now: it isn't named any longer.
func _out_forget(n: Dictionary, x: int, y: int) -> void:
	if int(n.get("ox", -1)) == x and int(n.get("oy", -1)) == y:
		for k in ["out", "ox", "oy"]:
			n.erase(k)

## The look for unseen land l is over with answer e (_edge_tick): the note keeps where it begins, or that all is seen.
func _way_all(r: int, n: Dictionary, e: int, l: Array) -> void:
	for k in ["all", "buy", "ex", "ey"]:
		n.erase(k)
	if e == 3:
		var at := _edge_dark(int(l[2]))
		n["ex"] = at.x
		n["ey"] = at.y
	if e == 2:
		n["all"] = 1
		n["buy"] = _way_seller(r)

## Cell `at` of the look for unseen land (block's place in _out_blocks * 16 + the cell of 4 x 4 tiles in it): a tile of it.
func _edge_at(at: int) -> Vector2i:
	var b := LOOK_PLACE_B
	var nb := 2 * OUT_R / b
	var bi := _out_blocks()[at >> 4]
	return Vector2i(posmod(home.x / b * b - OUT_R + bi % nb * b + at % 4 * 4 + 1, Defs.WORLD_W),
			home.y / b * b - OUT_R + bi / nb * b + (at & 15) / 4 * 4 + 1)

## The land nobody has seen beside that tile, OUT_R tiles from home at most; (-1, -1) if there is none.
func _edge_dark(at: int) -> Vector2i:
	for o: Vector2i in [Vector2i(4, 0), Vector2i(-4, 0), Vector2i(0, 4), Vector2i(0, -4)]:
		var e := _edge_at(at) + o
		if e.y >= 0 and e.y < Defs.WORLD_H and Defs.tile_dist(e, home) <= OUT_R and not _explore().is_explored(e.x, e.y):
			return Vector2i(posmod(e.x, Defs.WORLD_W), e.y)
	return Vector2i(-1, -1)

## One tick of the look for seen ground the town's people get to with land beside it that nobody has seen, OUT_R tiles from
## home at most: 0 = it goes on, 3 = there is some, at the look's cell, 1 = the look gives up, 2 = all of it is seen.
## look = [LOOK_EDGE or WAY_EDGE, 0, cell, ticks until the way there is asked for, blocks asked for].
func _edge_tick(l: Array) -> int:
	var ex = _explore()
	if ex == null:
		return 1
	if int(l[3]) > 0:
		var p := _edge_at(int(l[2]))
		l[3] = int(l[3]) - 1
		if int(l[3]) > 0:
			_warm_way(p, Vector2i.ONE)
			return 0
		var dark := _edge_dark(int(l[2])).x >= 0     # somebody may have seen it meanwhile
		if dark and (not _cut_off(p.x, p.y, Vector2i.ONE) or not CrewSail.home_ports(self).is_empty()):
			return 3
		l[2] = int(l[2]) + 1
	var blocks := EDGE_BLOCKS
	while int(l[2]) >> 4 < _out_blocks().size():
		var at := int(l[2])
		var q := _edge_at(at)
		if ex.seen_block(q.x, q.y):
			if blocks == 0:
				return 0
			blocks -= 1
			for i in range(at & 15, 16):
				var p := _edge_at((at >> 4 << 4) + i)
				if not ex.is_explored(p.x, p.y) or not world.passable(p.x, p.y):
					continue
				if _edge_dark((at >> 4 << 4) + i).x >= 0:
					l[2] = (at >> 4 << 4) + i
					l[3] = 1                         # the block's other cells: the way there is ready
					if at & 15 == 0:
						l[3] = OUT_WARM if int(l[4]) == 0 else OUT_WARM / 4
						l[4] = int(l[4]) + 1
						return int(int(l[4]) > EDGE_TRIES)
					return 0
		l[2] = ((at >> 4) + 1) << 4
	return 2

## One tick of the look farther out, the nearest blocks first (_out_blocks: a block is a deposit's cell); true = the answer
## is there. look = [WAY_OUT, the block's place in that order, ticks until the way there is asked for (then 1; -1 = ask for
## the way to the outpost), place for an outpost tried next (-2, -1: the way to the mine first), a mine's place on the
## deposit, and once a way to an outpost was refused: how many].
func _way_far(r: int, n: Dictionary, l: Array) -> bool:
	var ex = _explore()
	if ex == null:
		return true
	var c := Defs.DEPOSIT_CELL
	var nb := 2 * OUT_R / c
	var order := _out_blocks()
	var size: Vector2i = def(WAYS[r].kind).size
	if int(l[2]) == 0:
		var cells := WAY_CELLS
		while int(l[1]) < order.size():
			if cells == 0:
				return false
			var bi := order[int(l[1])]
			var q := Vector2i(home.x / c + bi % nb - nb / 2, home.y / c + bi / nb - nb / 2)
			if _out_past(n, (q * c) + Vector2i(c / 2, c / 2)):
				break
			if ex.seen_block(q.x * c, q.y * c):
				cells -= 1
				var d := _way_dep(r, q.x, q.y)
				var p := _way_spot(r, d, ex) if not d.is_empty() else Vector2i(-1, -1)
				if p.x >= 0:
					n["look"] = [WAY_OUT, int(l[1]), OUT_WARM, -2, p.x, p.y]
					return false
			l[1] = int(l[1]) + 1
		if _out_named(n):
			return true
		n["look"] = [WAY_EDGE, 0, 0, 0, 0, 0]
		return false
	var m := Vector2i(int(l[4]), int(l[5]))
	var i := int(l[3])
	var os: Vector2i = Defs.bdef(Outp.KIND).size
	if int(l[2]) < 0:
		var d: Dictionary = world.deposit(Industry.mine_deposit(self, m.x, m.y, size, 1 << int(WAYS[r].dep)))
		if _site_way(_way_op(m, i - 1), os):
			if _out_found(n, int(d.cx), int(d.cy), deposit_left(int(d.id)), int(WAYS[r].low)):
				return _out_named(n)
			n["look"] = [WAY_OUT, int(l[1]) + 1, 0, -2, 0, 0]
			return false
		l[2] = 1
		if l.size() < 7:
			l.append(0)
		l[6] = int(l[6]) + 1
		if int(l[6]) >= OUT_PLACES:
			l[3] = 144
		return false
	l[3] = i + 1
	if i < 0:                                    # an old save's look begins at -1
		if _cut_off(m.x, m.y, size) if i == -2 else not _site_way(m, size):
			l[3] = 144                           # nobody gets there on foot
		return false
	for step in LOOK_TRIES:                      # an outpost's centre 3, 9, 15 ... tiles from the mine, nearest first
		if i >= 144:
			var d: Dictionary = world.deposit(Industry.mine_deposit(self, m.x, m.y, size, 1 << int(WAYS[r].dep)))
			_out_forget(n, int(d.get("cx", -1)), int(d.get("cy", -1)))
			n["look"] = [WAY_OUT, int(l[1]) + 1, 0, -2, 0, 0]
			return false
		var p := _way_op(m, i)
		i += 1
		l[3] = i
		if _op_near(p, m) and _out_error(p) == "":
			if Outp.site_reach_error(self, Outp.KIND, p.x, p.y, os) == "":
				l[2] = -1
			return false
	return false

## Does an outpost at p reach as far as a mine at m?
static func _op_near(p: Vector2i, m: Vector2i) -> bool:
	return Vector2i(Defs.wrap_dx(p.x + 1, m.x), p.y + 1 - m.y).length_squared() <= WAY_REACH * WAY_REACH

## The i-th place for an outpost round a mine at m.
func _way_op(m: Vector2i, i: int) -> Vector2i:
	var nb := 2 * OUT_R / Defs.DEPOSIT_CELL
	var bi := _out_blocks()[i]
	return Vector2i(posmod(m.x + (bi % nb * 2 + 1 - nb) * 3 - 1, Defs.WORLD_W), m.y + (bi / nb * 2 + 1 - nb) * 3 - 1)

## A place for a mine on deposit d farther out, by the ground alone; (-1, -1) if the player hasn't seen the deposit or no
## such place on it, the town's own land holds it, or nothing can stand there.
func _way_spot(r: int, d: Dictionary, ex) -> Vector2i:
	var none := Vector2i(-1, -1)
	var at := Vector2i(int(d.cx), int(d.cy))
	if not d.tiles.any(func(t): return ex.is_explored(t.x, t.y)) or Outp.outpost_at(self, at) >= 0 \
			or _dug(WAYS[r].kind).has(int(d.id)):
		return none
	var size: Vector2i = def(WAYS[r].kind).size
	for i in d.tiles.size() * 4:
		var p := _way_foot(d, i)
		var free: bool = Defs.tile_dist(p, home) > Defs.COLONY_RADIUS and (civs == null or civs.owner_at(p.x, p.y) < 0)
		for oy in size.y:
			for ox in size.x:
				free = free and world.passable(p.x + ox, p.y + oy) and not world.decks.has(Defs.tkey(p.x + ox, p.y + oy))
		if free and _way_seen_at(p, size) and not _enclosed(p.x, p.y, size) and Industry.mine_deposit(self, p.x, p.y, size, 1 << int(d.kind)) == int(d.id):
			return p
	return none

## A look has ended: the used-up deposit gets its line, and a town that runs low its one warning. Enough left: no note.
func _way_answer(r: int, n: Dictionary) -> void:
	n.erase("look")
	var what: String = WAYS[r].what
	var left := int(n.get("left", 0))
	var warn: bool = n.has("low") and not n.has("told")
	var way := _way_line(r)
	if warn:
		n["told"] = 1
	if n.has("say"):
		var line := "A deposit of %s is used up: the mine has nothing left to dig. Hold left click on it to remove it (refund)." % what
		warn = warn and left > 0
		_event(line if warn or way == "" else line + " " + way)
	if warn:
		var line := "%s near home is running low: about %d left." % [what[0].to_upper() + what.substr(1), left] if left > 0 \
			else "There is no %s to dig near home." % what
		_event(line if way == "" else line + " " + way)
	n.erase("say")
	n.erase("left")
	if not n.has("low"):
		ways.erase(what)

# --- stone-dry: rock never comes back -------------------------------------------------------------------------------

const ROCK_LOW := 450        # stone still in the rock near home when the town is warned (about four quarries' worth)

## How the line about an empty gatherer goes. A quarry's says "another one" only when a place for one exists.
func _dry_line(b: Dictionary, end: String) -> void:
	var what: String = GATHER_WORDS.get(b.kind, "resources")
	var nm := Levels.name_of(b).to_lower()
	if int(b.dry) == 2 and ShutIn.shut_in(self, b):   # closed-off: another one elsewhere is not the answer
		_event("The %s is shut in by buildings: take one away." % nm)
	elif int(b.dry) == 2:
		_event("Colonists can't reach any more %s around the %s%s" % [what, nm, end])
	else:
		_event("The %s has run out of %s in range%s" % [nm, what, end])

## The end of an empty quarry's line once the look has the answer.
func _dry_end(place: bool) -> String:
	if place:
		return ": build another one near rock."
	var out := ", and no rock is left near home for another one."
	if rock.has("told"):
		return out
	if not endless():
		rock["told"] = 1
	return out + " " + _way_line(R.STONE)

## The way to stone once home has none, as the event and the HUD's shortage line say it.
func rock_way() -> String:
	return way_out(R.STONE)

func _op_lock() -> String:
	var at := String(Defs.bdef(Outp.KIND).tech)
	return "" if op_count() > 0 or tech.unlocked(at) else " Research %s first." % tech.name_of(at)

## One of the town's finished outposts has no quarry in its land yet, and none is known to have no place for one.
func _op_free() -> bool:
	if op_count() == 0:
		return false
	var has := {}
	for b in _quarries():
		has[claim_op(b)] = true
	for e in Outp.claims_of(self):
		if e.done and not has.has(int(e.bid)) and not _op_bare(int(e.bid)):
			return true
	return false

## A look found no place for a quarry in outpost op's land (rock.bare = the ids of such outposts).
func _op_bare(op: int) -> bool:
	for i in rock.get("bare", []):
		if int(i) == op:
			return true
	return false

func _op_note(op: int, place: bool) -> void:
	var ids: Array = []
	for i in rock.get("bare", []):
		if int(i) != op and building(int(i)) != null:
			ids.append(int(i))
	if not place:
		ids.append(op)
	if ids.is_empty():
		rock.erase("bare")
	else:
		rock["bare"] = ids

## Building or site b is gone, and its ground may take a quarry now: "no place near home" holds no longer, and the look
## for one starts (over). In the land of an outpost without a place it is that outpost that is looked at.
func _rock_again(b: Dictionary) -> void:
	if rock.is_empty():
		return
	var op := claim_op_at(center(b))
	var l: Array = rock.get("look", [])
	if op > 0 and _op_bare(op):
		if l.is_empty():
			rock["look"] = [LOOK_PLACE, op, 0, 0]
		return
	var at_home := not l.is_empty() and int(l[0]) != LOOK_COUNT and int(l[1]) == 0
	if not at_home and not rock.has("none"):
		return
	rock.erase("none")
	if at_home and int(l[0]) >= LOOK_OUT:
		rock.erase("ops")
	if at_home or l.is_empty():
		rock["look"] = [LOOK_PLACE, 0, 0, 0]

## Once a second: each of the town's quarries is looked at once an hour, on its own second (an empty one is marked and
## said, with or without a crew, and its crew goes free); the rock near home once a day until it runs low, and then
## once an hour (one placement check while the place it knows is still good). A look is only started here: it goes on
## one block a tick (_tick_look).
func _tick_rock() -> void:
	var sec := tick / 30
	for b in _quarries():
		if (int(b.id) + sec) % 25 == 0 and _town_quarry(b):
			var some := _gather_near(b) or _gather_tiles_at(b) > 0   # tick-730: the flood only when a short walk can't tell
			if some:
				if int(b.get("dry", 0)) == DRY_FAR:
					_try_rock(b)
				else:
					b.erase("dry")
			elif int(b.get("dry", 0)) == DRY_FAR:
				b.erase("dry")               # others cut that rock: it is used up like any other now
			_check_exhausted(b, some)
			if int(b.get("dry", 0)) != 0 and int(b.workers) > 0:
				set_workers(int(b.id), 0)
	if endless() or sec % 25 != pid % 25:
		return
	if rock.has("none"):
		_sites_in_logs()
	if rock.has("look"):
		return
	var daily := tick / 750 % 24 == pid % 24
	if daily:
		rock.erase("ops")                # the look farther out is due again
	if not rock.has("low"):
		if daily and int(produced[R.STONE]) > 0:
			rock["look"] = [LOOK_COUNT, 0, 0, 0]
	elif (daily or not rock.has("none")) and not _rock_known():
		rock["look"] = [LOOK_PLACE, 0, 0, 0]
	elif _out_due():
		_out_start()

## The town's quarries, id order, kept until the building list changes (a big town has hundreds of other buildings).
func _quarries() -> Array:
	var key := _bld_key()
	if _quar_key != key:
		_quar_key = key
		_quar = []
		for b in buildings:
			if b.kind == "quarry":
				_quar.append(b)
	return _quar

const LOOK_COUNT := 0        # a look that counts the stone left in the rock near home
const LOOK_PLACE := 1        # a look for a place for a quarry
const LOOK_OUT := 2          # a look for explored rock an outpost could stand at
const LOOK_EDGE := 3         # a look for land nobody has seen yet, once there is no such rock (_edge_tick)
const LOOK_COUNT_B := 51     # tiles a side of the block one tick counts
const LOOK_PLACE_B := 16     # places a side of the block one tick tries
const LOOK_TRIES := 6        # full placement checks a tick
const OUT_STONE := ROCK_LOW / 4   # stone one quarry must find farther out: less than a quarry's worth isn't worth an outpost
const OUT_R := 176           # tiles from home the look farther out goes (a multiple of LOOK_PLACE_B)
const OUT_WARM := 240        # ticks in which the ground on the way to a place it found is made ready, a chunk a tick
const OUT_GROUNDS := 3       # places refused in one block before the look goes on with the next

## One tick of the look that is under way. rock.look = [LOOK_*, outpost id (0 = home), where it goes on, stone so far];
## rock.say = [quarry id, 1 = its outpost has no place] for each empty quarry whose line waits for the answer.
## One town a tick, in the players' order: the others' looks wait where they are. Only making the way ready (LOOK_OUT's
## countdown, a chunk a tick) goes on beside it.
func _tick_look() -> void:
	var l: Array = rock.look
	if (int(l[0]) < LOOK_OUT or int(l[3]) <= 1) and not _my_turn():
		return
	var o = building(int(l[1])) if int(l[1]) > 0 else null
	if int(l[0]) == LOOK_COUNT:
		var part := _count_step(home, Defs.COLONY_RADIUS, null, int(l[2]))
		l[2] = part[0]
		l[3] = int(l[3]) + int(part[1])
		if int(l[3]) >= ROCK_LOW:
			rock.erase("look")               # enough: nothing to note
		elif int(l[2]) < 0:
			rock["low"] = 1
			rock["left"] = int(l[3])
			rock["look"] = [LOOK_PLACE, 0, 0, 0]
			return
	elif int(l[0]) == LOOK_OUT:
		if not _out_tick(l):
			return
		if not _out_named(rock):
			rock["look"] = [LOOK_EDGE, 0, 0, 0, 0]
			return
		rock.erase("look")
		_look_answer(0, not rock.has("none"))
	elif int(l[0]) == LOOK_EDGE:
		var e := _edge_tick(l)
		if e == 0:
			return
		_way_all(R.STONE, rock, e, l)
		rock.erase("look")
		_look_answer(0, not rock.has("none"))
	else:
		var gone: bool = int(l[1]) > 0 and o == null
		var part := [-1, Vector2i(-1, -1)] if gone else _place_step(center(o) if o != null else home,
			Defs.OUTPOST_R if o != null else Defs.COLONY_RADIUS, o, int(l[2]))
		l[2] = part[0]
		if int(l[2]) >= 0:
			return
		rock.erase("look")
		if int(l[1]) == 0:
			_rock_note(part[1])
			if _out_due():               # the town's lines wait for that answer too
				_out_start()
				return
		elif not gone and not o.has("held"):
			_op_note(int(l[1]), part[1].x >= 0)
		_look_answer(int(l[1]), part[1].x >= 0)
	_look_next()

## Nobody has looked in this tick yet, so this town may; the others wait.
func _my_turn() -> bool:
	if port_host != null:
		if port_host.look_tick == tick:
			return false
		port_host.look_tick = tick
	return true

## A look for a place has ended: the quarry it was for gets its line, then the town.
func _look_answer(op: int, found: bool) -> void:
	if rock.has("say"):
		var e: Array = rock.say[0]
		var b = building(int(e[0]))
		if op > 0 and (b == null or claim_op(b) != op):
			pass                         # another outpost's look (_rock_again): that quarry's own comes next
		elif op > 0 and not found:
			e[1] = 1
		elif op > 0 or int(e[1]) == 1:
			_say_dry(found)
	if op > 0:
		return
	if rock.has("left"):
		var line := "Rock near home is running low: about %d stone left. " % int(rock.left)
		rock.erase("left")
		if found and _op_free():
			_event(line + "Build a quarry at your outpost.")
		elif found and rock.has("all"):
			var none := _way_none(R.STONE)
			_event(line + none[0].to_upper() + none.substr(1) + ".")
		elif found and op_count() == 0:
			var way: String = ["Keep %d stone for an outpost, and explore " + (_way_edge(rock) + " to find rock for it.%s" if rock.has("ex") \
					else "to find rock farther out for it.%s"),
				"Keep %d stone for an outpost at " + _way_seen(R.STONE) + ", and build a quarry there.%s",
				"Keep %d stone for an outpost at rock farther away, and build a quarry there.%s"][int(rock.get("out", 2))]
			_event(line + way % [int(Defs.bdef(Outp.KIND).cost[R.STONE]), _op_lock()])
		elif found:                      # an outpost's quarry works already
			_event(line.strip_edges())
	if rock.has("none") and not rock.has("told"):
		rock["told"] = 1
		_event("No place for another quarry is left near home. " + _way_line(R.STONE))

## The first waiting quarry's line (none if the quarry is gone or has rock again).
func _say_dry(found: bool) -> void:
	var b = building(int(rock.say[0][0]))
	if b != null and int(b.get("dry", 0)) != 0 and int(b.dry) != DRY_FAR:
		_dry_line(b, _dry_end(found))
	rock.say.remove_at(0)
	if rock.say.is_empty():
		rock.erase("say")

## Starts the look the next waiting quarry needs, if any.
func _look_next() -> void:
	while rock.has("say") and not rock.has("look"):
		var e: Array = rock.say[0]
		var b = building(int(e[0]))
		var op: int = claim_op(b) if b != null else 0
		if op > 0 and int(e[1]) == 0:
			rock["look"] = [LOOK_PLACE, op, 0, 0]
		elif b == null or _rock_known():
			_say_dry(true)
		else:
			e[1] = 1
			rock["look"] = [LOOK_PLACE, 0, 0, 0]

## The look farther out is due: the town is short of rock, may build an outpost, and has not looked today or since an
## outpost was begun or lost (rock.ops = how many there were at the last look; rock.out = its answer, 1 or 0).
func _out_due() -> bool:
	return rock.has("low") and int(rock.get("ops", -1)) != op_count() and _explore() != null and not Outp.at_cap(self)

func _out_start() -> void:
	rock["ops"] = op_count()
	rock.erase("best")
	rock["look"] = [LOOK_OUT, 0, 0, 0]

func _explore():
	var me = port_host.player(pid) if port_host != null else null
	return me.explore if me != null else null

## The blocks of the square the look farther out goes over, nearest to home first (whole rings, each in rows).
static var _out_ring := PackedInt32Array()
static func _out_blocks() -> PackedInt32Array:
	if _out_ring.is_empty():
		var nb := 2 * OUT_R / LOOK_PLACE_B
		for d in range(1, nb, 2):
			for i in nb * nb:
				if maxi(absi(2 * (i % nb) + 1 - nb), absi(2 * (i / nb) + 1 - nb)) == d:
					_out_ring.append(i)
	return _out_ring

## One tick of the look farther out; true = over (_out_named has the answer). It compares the first few places an outpost
## could stand at, the nearest blocks first, and ends at one whose land holds OUT_LASTS: a place nobody gets to costs
## OUT_WARM ticks, and most of those lie far out. The third slot is the block's place in that order * 256 + the place in the
## block. The last slot counts down OUT_WARM ticks for a place it found, and then one question a tick: may an outpost stand
## there with stone to work (0), does the town get there as it must once it is placed (-1), has a quarry a place beside it
## (-2), and how much stone its land holds, a quarter a tick (-3 - the quarter - 4 * the stone so far). A refused place
## stays in the list behind that slot (its place in the block, + 256 = no way there on foot, + 512 = nor by boat) until the
## block is done: the rest of the block is tried too, but not the same ground again. It lies next to that place, so its wait
## is short.
func _out_tick(l: Array) -> bool:
	var ex = _explore()
	if ex == null:
		return true
	var b := LOOK_PLACE_B
	var nb := 2 * OUT_R / b
	var c := Vector2i(home.x / b * b, home.y / b * b)
	var order := _out_blocks()
	var k := int(l[2]) >> 8
	var i := int(l[2]) & 255
	if int(l[3]) != 0:
		var p := Vector2i(posmod(c.x - OUT_R + order[k] % nb * b + i % b, Defs.WORLD_W), c.y - OUT_R + order[k] / nb * b + i / b)
		var s: Vector2i = Defs.bdef(Outp.KIND).size
		var at := int(l[3])
		l[3] = at - 1
		if at > 1:
			_ahead_rock(p, s, at, ex, l, k, i)
			return false
		if at == 1:
			if _out_error(p) == "":
				if Outp.site_reach_error(self, Outp.KIND, p.x, p.y, s) == "" and _out_stone(p, ex) >= OUT_STONE:
					l[3] = -1
					return false
				l.append(i + (256 if _cut_off(p.x, p.y, s) else 0))
		elif at == -1:
			if _site_way(p, s):
				return false
			l.append(i + (256 if _cut_off(p.x, p.y, s) and not CrewSail.home_ports(self).is_empty() else 512))
		elif at == -2:
			if _quarry_beside(p, ex):
				return false
			l.append(i)
		else:
			var part := -3 - at
			var stone := part / 4 + _claim_stone(p, part % 4, ex)
			if part % 4 < 3:
				l[3] = -3 - (stone * 4 + part % 4 + 1)
				return false
			if _out_found(rock, p.x, p.y, stone, OUT_LASTS):
				return true
			i = 255                              # its neighbours have the same land
		if at >= -2:
			_out_forget(rock, p.x, p.y)
		l[3] = 0
		i += 1
	return _out_next(l, k, i, ex)

## The look farther out goes on at place i of block k of its order: the next place it finds, noted in l; true = there is no
## more land to look at. Nothing but l changes (_ahead_rock calls it with a copy, and with `most` full checks).
func _out_next(l: Array, k: int, i: int, ex, most := LOOK_TRIES) -> bool:
	var b := LOOK_PLACE_B
	var nb := 2 * OUT_R / b
	var c := Vector2i(home.x / b * b, home.y / b * b)
	var order := _out_blocks()
	if i > 255 or l.size() >= 4 + OUT_GROUNDS:
		k += 1
		i = 0
		l.resize(4)
	while k < order.size():                  # land nobody has seen, or at home, costs next to nothing
		var bi := order[k]
		var q := c + Vector2i(bi % nb * b - OUT_R, bi / nb * b - OUT_R)
		var mid := q + Vector2i(b / 2, b / 2)
		if _out_past(rock, mid):
			return true
		if ex.seen_block(q.x, q.y) and (Defs.tile_dist(q, home) > Defs.COLONY_RADIUS
				or Defs.tile_dist(q + Vector2i(b, b), home) > Defs.COLONY_RADIUS) and not _out_beside(mid):
			var part := _place_step(c, OUT_R, null, (bi << 8) + i, ex, l.slice(4), most)
			if part[1].x >= 0:
				l[3] = OUT_WARM if l.size() == 4 else OUT_WARM / 4
			if int(part[0]) >> 8 == bi:
				l[2] = (k << 8) + (int(part[0]) & 255)
			else:
				l[2] = (k + 1) << 8
				l.resize(4)
			return false
		k += 1
		i = 0
	return true

## Is q on the land of a place the look has found already?
func _out_beside(q: Vector2i) -> bool:
	var best: Array = rock.get("best", [])
	for i in range(0, best.size(), 3):
		if Defs.tile_dist(q, Vector2i(int(best[i]), int(best[i + 1]))) <= Defs.OUTPOST_R:
			return true
	return false

## May a quarry stand beside an outpost at p, joined to it on foot and with rock in range (placement_error asks for
## GATHER_MIN_TILES once the outpost stands)? The nearest few places are asked. With `ahead` only that one's ground is made
## ready, the first is 0 (_ahead_rock); false = there is none.
func _quarry_beside(p: Vector2i, ex, ahead := -1) -> bool:
	var q := int(def("quarry").radius)
	var s: Vector2i = def("quarry").size
	var reach := _gather_reach("quarry", p.x, p.y)       # the outpost and a quarry are the same size
	var tries := OUT_PLACES if ahead < 0 else ahead + 1
	for off: Vector2i in _rings(6):
		if absi(off.x) < s.x and absi(off.y) < s.y:
			continue
		var w := Vector2i(posmod(p.x + off.x, Defs.WORLD_W), p.y + off.y)
		var free := true
		for oy in s.y:
			for ox in s.x:
				free = free and world.passable(w.x + ox, w.y + oy) and ex.is_explored(w.x + ox, w.y + oy) \
						and not world.decks.has(Defs.tkey(w.x + ox, w.y + oy))
		if not free or (civs != null and civs.owner_at(w.x, w.y) >= 0):
			continue
		var joined := false
		for g in _ring_goals({"x": w.x, "y": w.y, "w": s.x, "h": s.y}):
			var t := Defs.key_tile(g)
			joined = joined or reach[(t.y - p.y - 1 + q) * (2 * q + 1) + Defs.wrap_dx(t.x, p.x) - 1 + q] == 1
		if not joined:
			continue
		tries -= 1
		if ahead >= 0:
			if tries == 0:
				_gather_reach("quarry", w.x, w.y)
				return true
			continue
		if _out_stone(w, ex) >= 3 * Defs.GATHER_MIN_TILES:      # 3 = the most a tile gives
			return true
		if tries == 0:
			return false
	return false

## The stone in seen rock an outpost at p would take in and its people get to on foot: quarter `part` of its land.
func _claim_stone(p: Vector2i, part: int, ex) -> int:
	var r := Defs.OUTPOST_R
	var x0 := p.x + 1 - r + part % 2 * r
	var y0 := p.y + 1 - r + part / 2 * r
	var terr := _tile_rect(x0, y0, r, r)
	var reach := PackedByteArray()
	var n := 0
	for k: int in def("quarry").gather:
		var each := int(Defs.GATHER[k][1])
		var i := terr.find(k)
		while i >= 0:
			var x := x0 + i % r
			var y := y0 + i / r
			var dx := x - p.x - 1
			var dy := y - p.y - 1
			if dx * dx + dy * dy <= r * r and ex.is_explored(x, y):
				if reach.is_empty():
					reach = _land_reach(p, part)
				if reach[i] == 1:
					n += each
			i = terr.find(k, i + 1)
	return n

## Which tiles of quarter `part` of the land of an outpost at p its people get to on foot (1 each), in rows.
func _land_reach(p: Vector2i, part: int) -> PackedByteArray:
	var r := Defs.OUTPOST_R
	return _area_reach(p, part, Rect2i(p.x + 1 - r + part % 2 * r, p.y + 1 - r + part / 2 * r, r, r))

## The same for any square: `part` = its number for an outpost at p (4 = the block of the look p lies in). Kept in
## _reach_memo as _gather_reach's answers are, by the same rule (_still).
func _area_reach(p: Vector2i, part: int, rect: Rect2i) -> PackedByteArray:
	var key := Vector4i(p.x, p.y, -1 - part, world.pass_ver)
	var starts: Array = []
	for g in _ring_goals({"x": p.x, "y": p.y, "w": 2, "h": 2}):
		starts.append(Defs.key_tile(g))
	var e = _reach_memo.get(key)
	if e != null and e[5] == rect and _still(e, 0):
		if reach_verify and Pathfind.reach_area(world, starts, rect) != e[0]:
			_verify_fail("_area_reach", p)
		return e[0]
	var out := Pathfind.reach_area(world, starts, rect)
	if starts.is_empty():
		return out
	if _reach_memo.size() > 4096:
		_reach_memo.clear()
	var a := rect.position
	var z := rect.end
	_reach_memo[key] = [out, _chg_base + _chg.size(), world.pass_ver, _region_tiles(starts[0], [a - Vector2i.ONE, z,
		Vector2i(a.x - 1, z.y), Vector2i(z.x, a.y - 1)] + starts), Rect2i(p.x - 1, p.y - 1, 4, 4), rect, a.y < 1]
	return out

## A chunk of the ground between the supply crate and a site of size s at p is made ready.
func _warm_way(p: Vector2i, s: Vector2i) -> void:
	if not buildings.is_empty():
		for g in _ring_goals(buildings[0]):
			Pathfind.warm_area(world, Defs.key_tile(g), _ring_goals({"x": p.x, "y": p.y, "w": s.x, "h": s.y}))
			break

## The stone in seen rock that a quarry at p could work on foot: rock across a river doesn't count.
func _out_stone(p: Vector2i, ex) -> int:
	var q := int(def("quarry").radius)
	var on: PackedByteArray = _rock_part(p.x + 1 - q, p.y + 1 - q, 2 * q + 1, 2 * q + 1, null, ex)[0]
	var reach := _gather_reach("quarry", p.x, p.y)
	var n := 0
	for i in on.size():
		if reach[i] == 1:
			n += on[i]
	return n

## Why no outpost could stand at p, whatever it costs and whatever is researched ("" = it could, if one can get there).
func _out_error(p: Vector2i) -> String:
	var e: String = Outp.outpost_error(port_host, self, p.x, p.y, false)
	if e != "":
		return e
	var s: Vector2i = Defs.bdef(Outp.KIND).size
	for oy in s.y:
		for ox in s.x:
			if not world.passable(p.x + ox, p.y + oy) or world.decks.has(Defs.tkey(p.x + ox, p.y + oy)):
				return "blocked by terrain"
	return "colonists can't reach it" if _enclosed(p.x, p.y, s) else ""

## The place for a quarry the town noted is still good.
func _rock_known() -> bool:
	return rock.has("x") and placement_error("quarry", int(rock.x), int(rock.y)) == ""

## Notes what a look for a place near home found, once the town's rock runs low (never in a sandbox).
func _rock_note(p: Vector2i) -> void:
	if endless():
		return
	if p.x < 0:
		rock["low"] = 1
		rock["none"] = 1
		rock.erase("x")
		rock.erase("y")
	elif rock.has("low"):
		rock.erase("none")
		rock["x"] = p.x
		rock["y"] = p.y

## The rock in the w x h tiles from (x0, y0) that can be worked from building `from` on foot (null = the supply crate):
## [1 per such tile, tiles, stone in them]. Land without rock costs no reach. With `ex` (the player's exploration) the
## rock he has seen counts instead, reached or not, and the first list holds the stone in each tile.
func _rock_part(x0: int, y0: int, w: int, h: int, from, ex = null) -> Array:
	var terr := _tile_rect(x0, y0, w, h)
	var on := PackedByteArray()
	var seen := PackedByteArray()        # explored? asked once for each of its cells: 1 = yes, 2 = no
	var cw := w / 4 + 2
	if ex != null:
		on.resize(w * h)
		seen.resize(cw * (h / 4 + 2))
	var reach := PackedByteArray()
	var tiles := 0
	var stone := 0
	for k: int in def("quarry").gather:
		var each := int(Defs.GATHER[k][1])
		var i := terr.find(k)
		while i >= 0:
			if ex != null:
				var ci := ((y0 & 3) + i / w >> 2) * cw + ((x0 & 3) + i % w >> 2)
				if seen[ci] == 0:
					seen[ci] = 1 if ex.is_explored(x0 + i % w, y0 + i / w) else 2
				if seen[ci] == 1:
					on[i] = each
					tiles += 1
					stone += each
				i = terr.find(k, i + 1)
				continue
			if reach.is_empty():
				var starts: Array = []
				if from == null and not buildings.is_empty():
					from = buildings[0]
				if from != null:
					for g in _ring_goals(from):
						starts.append(Defs.key_tile(g))
				reach = Pathfind.reach_area(world, starts, Rect2i(x0, y0, w, h))
				on.resize(w * h)
			if reach[i] == 1:
				on[i] = 1
				tiles += 1
				stone += each
			i = terr.find(k, i + 1)
	return [on, tiles, stone]

## Block `at` of the square a quarry within r tiles of c could work: [the next block, -1 = that was all; stone in it].
func _count_step(c: Vector2i, r: int, from, at: int) -> Array:
	var m := r + int(def("quarry").radius)
	var side := 2 * m + 1
	var nb := (side + LOOK_COUNT_B - 1) / LOOK_COUNT_B
	var x := at % nb * LOOK_COUNT_B
	var y := at / nb * LOOK_COUNT_B
	var f := _rock_part(c.x - m + x, c.y - m + y, mini(LOOK_COUNT_B, side - x), mini(LOOK_COUNT_B, side - y), from)
	return [at + 1 if at + 1 < nb * nb else -1, int(f[2])]

## Tries the places within r tiles of c from `at` on (block * 256 + place in it), one block at most: [where to go on,
## -1 = done; the place found, (-1, -1) = none]. Only places with rock enough in range (a running sum) are checked in
## full, `most` of them at most. With `ex` it is a place for an outpost beyond home on explored land, with
## OUT_STONE in one quarry's range (a rock tile gives 2, a boulder 3), and a place found gives where it is instead of -1;
## `refused` = the block's places the look farther out has asked for in vain (_out_tick): their ground is passed over,
## unless a place on it has more stone or, with no way there on foot, a shore.
func _place_step(c: Vector2i, r: int, from, at: int, ex = null, refused: Array = [], most := LOOK_TRIES) -> Array:
	var none := Vector2i(-1, -1)
	var nb := (2 * r + LOOK_PLACE_B - 1) / LOOK_PLACE_B
	var bi := at >> 8
	var bx := bi % nb * LOOK_PLACE_B
	var by := bi / nb * LOOK_PLACE_B
	var next := (bi + 1) << 8 if bi + 1 < nb * nb else -1
	var q := int(def("quarry").radius)
	var d := 2 * q + 1
	var w := LOOK_PLACE_B + d - 1
	var need: int = Defs.GATHER_MIN_TILES if ex == null else OUT_STONE   # tiles near home, stone farther out
	var f := _rock_part(c.x - r + bx + 1 - q, c.y - r + by + 1 - q, w, w, from, ex)
	if int(f[1 if ex == null else 2]) < need:
		return [next, none]
	var v := w + 1
	var sum := _sums(f[0], w) if ex == null else _sums_kept(Vector2i(bi, -1), f[0], PackedByteArray(), w)
	var grounds: Array = []             # per refused place: [1 = joined to it, by tile; the sums of the stone worked from it; no way there: 1 = on foot, 2 = nor by boat]
	for g in refused:
		var gp := Vector2i(posmod(c.x - r + bx + (int(g) & 255) % LOOK_PLACE_B, Defs.WORLD_W), c.y - r + by + (int(g) & 255) / LOOK_PLACE_B)
		if _ring_goals({"x": gp.x, "y": gp.y, "w": 2, "h": 2}).is_empty():
			continue
		var near := _area_reach(gp, 4, Rect2i(c.x - r + bx + 1 - q, c.y - r + by + 1 - q, w, w))
		grounds.append([near, _sums_kept(Vector2i(bi, int(g) & 255), f[0], near, w), int(g) >> 8])
	var coast := PackedInt32Array()     # sums of the water in the block and a ring round it, for grounds with no way on foot
	var tries := 0
	for i in range(at & 255, LOOK_PLACE_B * LOOK_PLACE_B):
		var x := i % LOOK_PLACE_B
		var y := i / LOOK_PLACE_B
		var a := y * v + x
		if bx + x >= 2 * r or by + y >= 2 * r \
				or sum[a + d * v + d] - sum[a + d * v] - sum[a + d] + sum[a] < need:
			continue
		var vain := false                   # (first of all: nothing but packed reads)
		for g in grounds:
			if g[0][(y + q - 1) * w + x + q - 1] == 1:
				var gs: PackedInt32Array = g[1]
				if g[2] == 1 and coast.is_empty():
					coast = _water_sums(c.x - r + bx - 1, c.y - r + by - 1, LOOK_PLACE_B + 3)
				vain = vain or gs[a + d * v + d] - gs[a + d * v] - gs[a + d] + gs[a] < need \
						or g[2] == 2 or (g[2] == 1 and not _by_water(coast, x, y))
		if vain:
			continue
		var p := Vector2i(posmod(c.x - r + bx + x, Defs.WORLD_W), c.y - r + by + y)
		if not world.passable(p.x, p.y):
			continue
		if ex != null and (Defs.tile_dist(p, home) <= Defs.COLONY_RADIUS or not ex.is_explored(p.x, p.y)
				or Outp.near_own(self, Vector2i(posmod(p.x + 1, Defs.WORLD_W), p.y + 1))):
			continue
		if tries == most:
			return [(bi << 8) + i, none]
		tries += 1
		if ex != null:
			if _out_error(p) == "":
				return [(bi << 8) + i, p]
		elif placement_error("quarry", p.x, p.y) == "":
			return [-1, p]
	return [next, none]

## _sums of the water in the w x w tiles from (x0, y0).
func _water_sums(x0: int, y0: int, w: int) -> PackedInt32Array:
	var terr := _tile_rect(x0, y0, w, w)
	var on := PackedByteArray()
	on.resize(w * w)
	var i := terr.find(T.WATER)
	while i >= 0:
		on[i] = 1
		i = terr.find(T.WATER, i + 1)
	return _sums(on, w)

## Outp._coastal for the 2 x 2 place (x, y) of a block, from _water_sums of the block and a ring round it: water in the
## 4 x 4 tiles round it, its own 2 x 2 left out.
static func _by_water(s: PackedInt32Array, x: int, y: int) -> bool:
	var v := LOOK_PLACE_B + 4
	var a := y * v + x
	var b := a + v + 1
	return s[a + 4 * v + 4] - s[a + 4 * v] - s[a + 4] + s[a] > s[b + 2 * v + 2] - s[b + 2 * v] - s[b + 2] + s[b]

## _sums of `on` where `near` is 1 (empty = everywhere), kept for the look's next step: only for the very same lists.
func _sums_kept(key: Vector2i, on: PackedByteArray, near: PackedByteArray, w: int) -> PackedInt32Array:
	var e = _sum_memo.get(key)
	if e != null and e[0] == on and e[1] == near:
		return e[2]
	var got := on
	if not near.is_empty():
		got = on.duplicate()
		for i in got.size():
			if near[i] == 0:
				got[i] = 0
	if _sum_memo.size() >= 32:
		_sum_memo.clear()
	var out := _sums(got, w)
	_sum_memo[key] = [on, near.duplicate(), out]
	return out

## Running sums of a w x w square: out[y * (w + 1) + x] = the sum of `on` above and left of (x, y).
static func _sums(on: PackedByteArray, w: int) -> PackedInt32Array:
	var v := w + 1
	var sum := PackedInt32Array()
	sum.resize(v * v)
	for y in w:
		var row := 0
		var to := (y + 1) * v + 1
		for x in w:
			row += on[y * w + x]
			sum[to + x] = sum[to + x - v] + row
	return sum

## A place (top-left tile) within r tiles of c where a quarry may be built now, (-1, -1) = none. The whole look at once
## (tools and tests): the town itself looks one step a tick.
func quarry_place(c: Vector2i, r: int, from = null) -> Vector2i:
	var at := 0
	while at >= 0:
		var part := _place_step(c, r, from, at)
		at = part[0]
		if part[1].x >= 0:
			return part[1]
	return Vector2i(-1, -1)

## Nearest gatherable, unreserved tile around a building (fixed ring order = deterministic).
## simfix4: tiles colonists can't walk to from the building (`_gather_reach`) are never tried; a tile whose search
## failed anyway (a detour past the search area from where the worker stood) is skipped until the world changes
## (`world_mark`, saved as a negative expiry), not retried every SKIP_TICKS.
func _find_gather(b: Dictionary, types: Array, radius: int) -> int:
	var c := center(b)
	var skip := {}
	var keep: Array = []
	var mark := -world_mark()
	for e in b.skip:
		if e[1] > tick or e[1] == mark:
			skip[e[0]] = true
			keep.append(e)
	if keep.size() != b.skip.size():
		b.skip.assign(keep)   # Both commons searches share the saved list.
	var reach := _gather_reach(b.kind, b.x, b.y, radius)
	var w2 := 2 * radius + 1
	# perf5: the same tests, cheapest first (packed reach and terrain-table reads before the dictionary ones).
	var tab: PackedByteArray = _gather_tab(b.kind, false) if types == def(b.kind).gather else _types_tab(types)
	# perf5 (QA run 2 S2-1, the dawn burst): only the ring positions whose terrain is in `tab` (`_gather_cands`,
	# cached until a tile in range is edited), so a worker whose range is mostly cut no longer reads every tile.
	# Same tiles in the same ring order, the same tests: the same first match.
	var rings := _rings(radius)
	var shared := not others.is_empty()     # MP-CORE (plan bug 4): another colony's reserved tiles are taken too
	for j: int in _gather_cands(2 * int(b.id) if b.has("id") else null, c, radius, tab):
		var off: Vector2i = rings[j]
		if reach[(off.y + radius) * w2 + off.x + radius] == 0:
			continue
		var x := c.x + off.x
		var y := c.y + off.y
		var tk := Defs.tkey(x, y)
		if reserved.has(tk) or skip.has(tk) or world.blocked.has(tk):
			continue
		if civs == null or civs.owner_at(x, y) < 0:   # lane civs
			if shared and reserved_by_other(tk):   # (last: only the tile it would take pays the call; same answer)
				continue
			return tk
	return -1

## perf5 (QA run 2 S2-1): indices into `_rings(radius)` round `c` whose terrain is in `tab`, in ring order. Kept per
## `key` (2 * building id for _find_gather, 2 * id + 1 for _gather_tiles_at; null = a dictionary with no id, e.g. a
## test's stand-in building: built fresh, never kept; the stored centre/radius/stamp/tab still guard every reuse)
## until a tile in the range's chunks is edited (World.edit_ver, bumped by every set_tile) or every edit is replaced
## (World.load_ver): terrain changes only through those, so the list is what a fresh scan would give.
## Derived, never saved. (Reads every tile in range once per rebuild, as gather_count does at placement.)
## Lane cit-perf: an edit in the range's chunks no longer rebuilds the list (every gather, regrow or till in town did,
## 0.3-0.75 ms per worker think on the cloud runner, bursts of 3-6 ms at dawn with 21 people): the square's terrain is
## kept (`_tile_window`); only its part in the chunks whose World.edit_ver moved is re-read, as row runs
## (`_gather_cands_chunks`), and only the positions whose test flipped are patched in (bsearch: the list stays in ring
## order). Same tiles, same tests, same list as a fresh scan.
func _gather_cands(key, c: Vector2i, radius: int, tab: PackedByteArray) -> PackedInt32Array:
	var sig := _range_sig(c, radius)
	var e = _gcand.get(key)
	if e != null and e[0] == c and e[1] == radius and e[3] == tab:
		if e[2] == sig:
			return e[4]
		var vers := _chunk_vers(c, radius)
		var ov: PackedInt64Array = e[6]
		if vers.size() != ov.size() or vers[vers.size() - 1] != ov[ov.size() - 1]:
			# a load replaced every edit: re-read the whole square
			var now := _tile_window(c, radius)
			var was: PackedByteArray = e[5]
			if now != was:
				var w2 := 2 * radius + 1
				var inv := _ring_index(radius)
				var out: PackedInt32Array = e[4]
				for row in w2:
					var a := row * w2
					if now.slice(a, a + w2) == was.slice(a, a + w2):
						continue
					for i in range(a, a + w2):
						var hit: int = tab[now[i]]
						if hit == tab[was[i]] or inv[i] < 0:
							continue
						var at := out.bsearch(inv[i])
						if hit == 1:
							out.insert(at, inv[i])
						else:
							out.remove_at(at)
				e[4] = out
				e[5] = now
		else:
			_gather_cands_chunks(e, c, radius, tab, vers, ov)
		e[2] = sig
		e[6] = vers
		if reach_verify and _gather_cands_fresh(c, radius, tab) != e[4]:
			_verify_fail("_gather_cands", c)
		return e[4]
	var win := _tile_window(c, radius)
	var inv2 := _ring_index(radius)
	var out2 := PackedInt32Array()
	for i in win.size():
		if tab[win[i]] == 1 and inv2[i] >= 0:
			out2.append(inv2[i])
	out2.sort()                        # window order -> ring order (indices into `rings`)
	if key == null:
		return out2
	if _gcand.size() > 512:
		_gcand.clear()
	_gcand[key] = [c, radius, sig, tab, out2, win, _chunk_vers(c, radius)]
	return out2

## Lane cit-perf: _range_sig's chunks one by one (World.edit_ver of each, in _range_sig's order), then World.load_ver.
func _chunk_vers(c: Vector2i, r: int) -> PackedInt64Array:
	var cs := Defs.CHUNK_SIZE
	var ev: Dictionary = world.edit_ver
	var out := PackedInt64Array()
	var cy0 := maxi(c.y - r, 0) / cs
	var cy1 := mini(c.y + r, Defs.WORLD_H - 1) / cs
	var cx0 := floori(float(c.x - r) / cs)
	var cx1 := floori(float(c.x + r) / cs)
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			out.append(int(ev.get(World_chunk_key(cx, cy), 0)))
	out.append(world.load_ver)
	return out

## Lane cit-perf: patch entry `e` of _gather_cands from the chunks whose World.edit_ver moved since `ov` (`vers` now):
## only the square's part inside each such chunk is re-read (row runs), and only the tiles whose test flipped are
## patched in or out of the list. Terrain changes only through set_tile, which bumps its chunk's edit_ver, so the
## other chunks' part of the square is as it was.
func _gather_cands_chunks(e: Array, c: Vector2i, r: int, tab: PackedByteArray, vers: PackedInt64Array,
		ov: PackedInt64Array) -> void:
	var cs := Defs.CHUNK_SIZE
	var w2 := 2 * r + 1
	var wx0 := c.x - r
	var wy0 := c.y - r
	var was: PackedByteArray = e[5]
	var out: PackedInt32Array = e[4]
	var inv := _ring_index(r)
	var cy0 := maxi(c.y - r, 0) / cs
	var cy1 := mini(c.y + r, Defs.WORLD_H - 1) / cs
	var cx0 := floori(float(c.x - r) / cs)
	var cx1 := floori(float(c.x + r) / cs)
	var idx := 0
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			idx += 1
			if vers[idx - 1] == ov[idx - 1]:
				continue
			var ch: PackedByteArray = world.get_chunk(posmod(cx, Defs.WORLD_WIDTH_CHUNKS), cy)
			var ty0 := maxi(wy0, cy * cs)
			var ty1 := mini(wy0 + w2 - 1, cy * cs + cs - 1)
			var dx0 := maxi(0, cx * cs - wx0)
			var dx1 := mini(w2 - 1, cx * cs + cs - 1 - wx0)
			var run := dx1 - dx0 + 1
			var lx0 := wx0 + dx0 - cx * cs
			for ty in range(ty0, ty1 + 1):
				var ro := (ty - cy * cs) * cs + lx0
				var a := (ty - wy0) * w2 + dx0
				var seg := ch.slice(ro, ro + run)
				if seg == was.slice(a, a + run):
					continue
				for k in run:
					var nb: int = seg[k]
					var ob: int = was[a + k]
					if nb == ob:
						continue
					was[a + k] = nb
					var hit: int = tab[nb]
					var j: int = inv[a + k]
					if hit == tab[ob] or j < 0:
						continue
					var at := out.bsearch(j)
					if hit == 1:
						out.insert(at, j)
					else:
						out.remove_at(at)
	e[4] = out
	e[5] = was

## The list as perf5 built it (one world.tile per ring position): reach_verify's reference.
func _gather_cands_fresh(c: Vector2i, radius: int, tab: PackedByteArray) -> PackedInt32Array:
	var rings := _rings(radius)
	var out := PackedInt32Array()
	for j in rings.size():
		var off: Vector2i = rings[j]
		if tab[world.tile(c.x + off.x, c.y + off.y)] == 1:
			out.append(j)
	return out

## Lane cit-perf: the terrain of the (2 r + 1)^2 square round `c`, row-major, exactly as world.tile reads it (x wraps,
## ice off the map), copied as row runs straight from the chunk arrays.
func _tile_window(c: Vector2i, r: int) -> PackedByteArray:
	return _tile_rect(c.x - r, c.y - r, 2 * r + 1, 2 * r + 1)

## Lane cit-perf: the terrain of the w x h box whose top-left tile is (x0, y0), row-major, as world.tile reads it.
func _tile_rect(x0: int, y0: int, w: int, h: int) -> PackedByteArray:
	var cs := Defs.CHUNK_SIZE
	var out := PackedByteArray()
	for ty in range(y0, y0 + h):
		if ty < 0 or ty >= Defs.WORLD_H:
			var ice := PackedByteArray()
			ice.resize(w)
			ice.fill(T.ICE)
			out.append_array(ice)
			continue
		var row := (ty % cs) * cs
		var cyk := ty / cs
		var dx := 0
		while dx < w:
			var wx := posmod(x0 + dx, Defs.WORLD_W)
			var lx := wx % cs
			var run := mini(cs - lx, w - dx)
			var ch: PackedByteArray = world.get_chunk(wx / cs, cyk)
			out.append_array(ch.slice(row + lx, row + lx + run))
			dx += run
	return out

## Lane cit-perf: terrain id -> 1 if Defs.PASSABLE (a byte table for the flood loops).
static func _pass_tab() -> PackedByteArray:
	if _pass_bytes.is_empty():
		_pass_bytes.resize(256)
		for t in Defs.PASSABLE.size():
			_pass_bytes[t] = 1 if Defs.PASSABLE[t] else 0
	return _pass_bytes

## Lane cit-perf: square index ((oy + r) * (2 r + 1) + ox + r) -> index of (ox, oy) in _rings(r), -1 past RING_MAX.
static func _ring_index(radius: int) -> PackedInt32Array:
	var got = _ring_inv.get(radius)
	if got == null:
		var rings := _rings(radius)
		var w2 := 2 * radius + 1
		got = PackedInt32Array()
		got.resize(w2 * w2)
		got.fill(-1)
		for j in rings.size():
			var off: Vector2i = rings[j]
			got[(off.y + radius) * w2 + off.x + radius] = j
		_ring_inv[radius] = got
	return got

## perf5 (S2-1): gather_tiles(b.kind, b.x, b.y) for a standing gatherer, whose worker asks at every think that finds
## nothing (_check_exhausted): the count over its cached gatherable-or-regrowing positions (gather_count's square and
## tests; a count doesn't depend on order). Placement keeps the plain scan (one-off spots: nothing to reuse).
func _gather_tiles_at(b: Dictionary) -> int:
	var d := def(b.kind)
	var r := int(d.radius)
	if r > RING_MAX:
		return gather_tiles(b.kind, b.x, b.y)
	var sz: Vector2i = d.size
	var c := Vector2i(posmod(int(b.x) + sz.x / 2, Defs.WORLD_W), int(b.y) + sz.y / 2)
	var reach := _gather_reach(b.kind, b.x, b.y)
	var w2 := 2 * r + 1
	var rings := _rings(r)
	var n := 0
	for j: int in _gather_cands(2 * int(b.id) + 1 if b.has("id") else null, c, r, _gather_tab(b.kind, true)):
		var off: Vector2i = rings[j]
		if reach[(off.y + r) * w2 + off.x + r] == 1:
			n += 1
	return n

const NEAR_TRIES := 4        # nearest tiles the short walk tries

## tick-730: true = _gather_tiles_at(b) is over 0, known without its flood (~1 ms, the heaviest tick of a small town's
## first hour): one of the nearest tiles it counts has a walk to the building's ring, step by step straight at it. Such a
## walk stays inside the square the flood covers and steps as the flood does (four ways, on passable ground), so the
## flood would join it too. False = not known: ask _gather_tiles_at.
func _gather_near(b: Dictionary) -> bool:
	var d := def(b.kind)
	var r := int(d.radius)
	if r > RING_MAX:
		return false
	var sz: Vector2i = d.size
	var mid := Vector2i(sz.x / 2, sz.y / 2)
	var c := Vector2i(posmod(int(b.x) + mid.x, Defs.WORLD_W), int(b.y) + mid.y)
	var rings := _rings(r)
	var tries := 0
	for j: int in _gather_cands(2 * int(b.id) + 1, c, r, _gather_tab(b.kind, true)):
		if tries == NEAR_TRIES:
			return false
		tries += 1
		if _straight_walk(b, sz, mid + rings[j]):
			if reach_verify and _gather_tiles_at(b) == 0:
				_verify_fail("_gather_near", c)
			return true
	return false

## Can a colonist beside tile p (from b's top-left) walk to b's ring, each step nearer to it? Reads only.
func _straight_walk(b: Dictionary, sz: Vector2i, p: Vector2i) -> bool:
	var ring := Rect2i(-1, -1, sz.x + 2, sz.y + 2)
	var foot := Rect2i(Vector2i.ZERO, sz)
	if ring.grow(1).has_point(p):            # beside the ring: a ring tile next to it will do
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				var q := p + Vector2i(ox, oy)
				if q != p and ring.has_point(q) and not foot.has_point(q) and world.passable(b.x + q.x, b.y + q.y):
					return true
		return false
	var to := Vector2i(clampi(p.x, -1, sz.x), clampi(p.y, -1, sz.y))
	var at := p + (to - p).sign()
	if not world.passable(b.x + at.x, b.y + at.y):
		return false
	while at != to:                          # (the ring's nearest tile: the last step lands on it)
		var way := to - at
		var a := at + Vector2i(signi(way.x), 0)
		var z := at + Vector2i(0, signi(way.y))
		if absi(way.y) > absi(way.x):
			var k := a
			a = z
			z = k
		if a != at and world.passable(b.x + a.x, b.y + a.y):
			at = a
		elif z != at and world.passable(b.x + z.x, b.y + z.y):
			at = z
		else:
			return false
	return true

## perf5: a stamp of the terrain edits in the chunks a (2r+1)^2 square round `c` touches: the sum of their
## World.edit_ver counters (each only grows, so any edit there changes the sum) plus World.load_ver above them.
func _range_sig(c: Vector2i, r: int) -> int:
	var cs := Defs.CHUNK_SIZE
	var ev: Dictionary = world.edit_ver
	var sig: int = world.load_ver << 40
	var cy0 := maxi(c.y - r, 0) / cs
	var cy1 := mini(c.y + r, Defs.WORLD_H - 1) / cs
	var cx0 := floori(float(c.x - r) / cs)
	var cx1 := floori(float(c.x + r) / cs)
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			sig += int(ev.get(World_chunk_key(cx, cy), 0))
	return sig

static func World_chunk_key(cx: int, cy: int) -> int:
	return cy * Defs.WORLD_WIDTH_CHUNKS + posmod(cx, Defs.WORLD_WIDTH_CHUNKS)

## perf5: terrain id -> 1 if `types` has it.
static func _types_tab(types: Array) -> PackedByteArray:
	var tab := PackedByteArray()
	tab.resize(256)
	for t in types:
		tab[int(t)] = 1
	return tab

## Next farm job: [tile key, "harvest"|"plant"|"till"] or [].
## The first free field to harvest, else to plant, else to till (field order). Lane dawn: one pass over the fields
## (each tile read once) instead of one per job kind; same answer.
func _farm_job(b: Dictionary) -> Array:
	var plant: Array = []
	var till: Array = []
	var shared := not others.is_empty()     # MP-CORE (plan bug 4): a field tile another colony works is taken
	# (another colony's reservation is tested last, only for a tile that would be taken: the same answer)
	for tk in b.field:
		if reserved.has(tk) or world.blocked.has(tk):
			continue
		var p := Defs.key_tile(tk)
		var t: int = world.tile(p.x, p.y)
		if t == T.RIPE:
			if shared and reserved_by_other(tk):
				continue
			return [tk, "harvest"]
		if t == T.FARMLAND:
			if plant.is_empty() and not (shared and reserved_by_other(tk)):
				plant = [tk, "plant"]
		elif till.is_empty() and TILLABLE.has(t) and not (shared and reserved_by_other(tk)) \
				and (_dk.is_empty() or not _dk.has(tk)) and not roads.has(tk):   # v0.2.2: never till a bridge deck; cross-fix a7: nor a road
			till = [tk, "till"]
	return plant if not plant.is_empty() else till

## The fields a farm would take at its level: the nearest soil tiles, at most Levels.farm_fields, none indoors.
## `guard` (an upgrade, and every farm above L1): never a road, another farm's field, foreign land or ground too far from
## the town; the fields it already has come first, so a step up never costs it one that is still good.
func _pick_field(b: Dictionary, guard := false) -> Array:
	var lv := Levels.lv(b)
	var most := Levels.farm_fields(lv)
	if most <= 0:
		return []
	guard = guard or lv > 1
	var taken := _farm_taken(b) if guard else {}
	var own := {}
	if guard:
		for tk in b.get("field", []):
			own[int(tk)] = true
	var out: Array = []
	var had := 0
	var c := center(b)
	for off: Vector2i in _rings(Levels.farm_radius(lv)):
		if not guard and out.size() >= most:
			break
		var x := c.x + off.x
		var y := c.y + off.y
		var tk := Defs.tkey(x, y)
		if world.blocked.has(tk):
			continue
		# keep a walkway: skip the ring of tiles touching the farm building itself
		var rx := Defs.wrap_dx(x, b.x)
		if rx >= -1 and rx <= b.w and y >= b.y - 1 and y <= b.y + b.h:
			continue
		var t: int = world.tile(x, y)
		if (TILLABLE.has(t) or t == T.FARMLAND or t == T.CROP or t == T.RIPE) \
				and (_dk.is_empty() or not _dk.has(tk)):   # v0.2.2: a bridge deck is no field
			if guard and not _field_free(tk, x, y, own.has(tk), taken):
				continue
			out.append(tk)
			had += int(own.has(tk))
	if not guard or out.size() <= most:
		return out
	var room := most - mini(had, most)   # new tiles that fit beside the ones it had
	var kept: Array = []
	for tk in out:                       # nearest first, as the workers take them
		if kept.size() >= most:
			break
		if own.has(tk):
			kept.append(tk)
		elif room > 0:
			room -= 1
			kept.append(tk)
	return kept

## May a farm above L1 (or one going up) take soil tile tk? `mine`: it is its field already.
func _field_free(tk: int, x: int, y: int, mine: bool, taken: Dictionary) -> bool:
	if roads.has(tk):
		return false
	for o in others:
		if o.roads.has(tk):
			return false
	if civs != null and civs.owner_at(posmod(x, Defs.WORLD_W), y) >= 0:
		return false
	if mine:
		return true
	return not taken.has(tk) and (Defs.tile_dist(Vector2i(posmod(x, Defs.WORLD_W), y), home) <= Defs.COLONY_RADIUS \
		or Outp.claim_tile_error(self, "farm", x, y) == "")

## The fields of every other farm, ours and other colonies': {tile key: true}.
func _farm_taken(b: Dictionary) -> Dictionary:
	var out := {}
	for c in [self] + others:
		for o in c.buildings:
			if o.kind == "farm" and not (c == self and int(o.id) == int(b.get("id", 0))):
				for tk in o.field:
					out[int(tk)] = true
	return out

## Lane farm-levels: farm b takes the fields of its level. "fl" = the level they were taken at (kept and saved), so an old
## save's farm above L1 is seen once by refield_old and a joiner never picks again what the host has.
func refield(b: Dictionary, guard := true) -> void:
	var was: Array = b.get("field", [])
	b.field = _pick_field(b, guard)
	if Levels.lv(b) > 1:
		b.fl = Levels.lv(b)
		_plough_under(b, was + _left_fields(b))

## Crops in farm b's old reach that it does not hold: it left its inner fields when its lot grew (L2). Only farms make
## crops, and _plough_under spares the fields of the others.
func _left_fields(b: Dictionary) -> Array:
	var out: Array = []
	var c := center(b)
	for off: Vector2i in _rings(Levels.farm_radius(Levels.FARM_INDOOR - 1)):
		if world.tile(c.x + off.x, c.y + off.y) in [T.FARMLAND, T.CROP, T.RIPE]:
			out.append(Defs.tkey(c.x + off.x, c.y + off.y))
	return out

## Farm b went up a level: the fields it leaves (`was`: some as its lot grows, all of them indoors) go back to the ground
## the world was made with there, or to cleared ground (DIRT, as place() leaves it) where that was trees, bushes or rock.
## The crops on them are lost. Another farm's field stays with it, and a tile with something built, laid or piled on it,
## or that is no field any more, is left alone.
## Below FARM_INDOOR so is one somebody is at work on: the next step clears it.
func _plough_under(b: Dictionary, was: Array) -> void:
	var taken := _farm_taken(b)
	var all: Array = [self] + others
	for k in was:
		var tk := int(k)
		var p := Defs.key_tile(tk)
		if b.field.has(tk) or Levels.lv(b) < Levels.FARM_INDOOR and (reserved.has(tk) or reserved_by_other(tk)):
			continue
		if taken.has(tk) or world.blocked.has(tk) or _dk.has(tk) or not world.tile(p.x, p.y) in [T.FARMLAND, T.CROP, T.RIPE]:
			continue
		if all.any(func(o) -> bool: return o.roads.has(tk) or o.ground.has_pile(tk)):
			continue
		if reserved.has(tk):
			_drop_task_on_tile(tk)          # a farmer on the way to till it would make it farmland again
		for o in all:
			o.regrow.erase(tk)              # nothing ripens here any more
		var g: int = world.base_tile(p.x, p.y)
		world.set_tile(p.x, p.y, g if TILLABLE.has(g) else T.DIRT)

## A world saved before farms grew by level: every farm above L1 takes its level's fields, once (Sim, everything loaded).
func refield_old() -> void:
	for b in buildings:
		if b.kind == "farm" and b.done and Levels.lv(b) > 1 and not b.has("fl"):
			refield(b)

# --- Doing it -----------------------------------------------------------------------

## Plan the walk for the current stage; arrive at once if already there.
func _go(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var goals := {}
	var gb = null           # fs-perf-2: the building to stand around; its ring is built below, once a search is spent
	var aim := Vector2i.ZERO
	match t.k:
		"haul":
			if t.s == "src" and int(t.from) == -2:     # lane hauling: a pile on the ground
				aim = Defs.key_tile(t.g)
				goals = _tile_goals(aim, true)
			else:
				var bid: int = t.from if t.s == "src" else t.to
				var b = _nearest_storage(a) if bid == 0 else building(bid)
				if b == null:
					_abort(a)
					return
				gb = b
				aim = center(b)
		"gather", "farm":
			if t.s == "go":
				var p := Defs.key_tile(t.t)
				goals = _tile_goals(p, t.k == "farm")
				aim = p
			else:
				var b = building(t.b)
				if b == null:
					_abort(a)
					return
				gb = b
				aim = center(b)
		"build", "mill", "tend", "craft", "douse":
			var b = building(t.b)
			if b == null:
				_abort(a)
				return
			gb = b
			aim = center(b)
		"herd":
			if t.s == "go":
				var c = creatures.by_id(t.c) if creatures != null else null
				if c == null:
					_abort(a)
					a.wait = 30
					return
				aim = Vector2i(c.x / Defs.SUB, c.y / Defs.SUB)
				goals = _tile_goals(aim, true)
			else:
				var b = building(t.b)
				if b == null:
					_abort(a)
					return
				gb = b
				aim = center(b)
		"wander":
			var p := Defs.key_tile(t.t)
			if world.passable(p.x, p.y):
				goals[t.t] = true
			aim = p
		"shelter":
			var b = _refuge(a)
			if b == null:
				a.wait = 30
				return
			t.dest = b.id
			if is_housing_kind(b.kind):
				move_bed(a, int(b.id))
			gb = b
			aim = center(b)
		"wupg":                                    # v0.2.1 L11: stand next to the wall piece
			aim = Defs.key_tile(int(t.b))
			goals = _tile_goals(aim, true)
		"arm":                                     # army wave 1 (defences H9): storage, then the piece's tile (last: perf, army-perf-n1)
			if t.s == "src":
				var b = _nearest_storage(a)
				if b == null:
					_abort(a)
					return
				gb = b
				aim = center(b)
			else:
				if int(t.j) >= _SUP_ROW:
					aim = supply.row_tile(int(t.j)) if supply != null else Vector2i(-1, -1)   # wire-d4: army row
				elif defences == null:
					_abort(a)
					return
				else:
					aim = defences.key_tile(int(t.j))
				if aim.x < 0:
					_abort(a)
					return
				goals = _tile_goals(aim, true)
	if _paths_left <= 0:
		return               # out of path budget this tick: try again next tick
	if op_count() > 0 and CrewSail.divert(self, a):
		return               # v0.2.3 crew boats: this leg crosses water (home <-> island claim); CrewSail.tick runs it
	var fw := _far_weight(_agent_tile(a), aim) if op_count() > 0 else 1   # v0.2.3 outposts (lane out-colony)
	if fw > _paths_left:
		return               # a far search needs fw of the tick's searches (FAR_W_MAX <= PATHS_PER_TICK): next tick
	_paths_left -= fw
	if gb != null:
		goals = _ring_goals(gb)   # a pure read: same goals, skipped when out of budget (dusk: ~480 of 500 calls)
	var path
	if fw > 1:               # a long walk to or from a claim: a bigger search, counted as fw of the tick's searches
		path = Pathfind.find(world, _agent_tile(a), goals, aim, Pathfind.MAX_EXPAND * fw)
	else:
		path = Pathfind.find(world, _agent_tile(a), goals, aim) if orders == null else orders.path_for(self, a, goals, aim)   # orders2: a sliced search's path
	var shut := false        # lane closed-in: shut in by buildings and no way over them
	if path == null or path.is_empty():   # no way, or his work is next to him: he may stand in a gap that was built shut
		shut = _shut_in(a)
		var n := int(a.get("pf", 0)) + 1 - PF_HOME
		# (Asked before his turn: who is only cut off, by water or a wall, never waits for a look somebody else took.)
		if shut or (path == null and n >= 0 and n % OUT_AGAIN == 0 and _in_pocket(a, Defs.REACH_FLOOD_TILES)):
			if _out_left <= 0:
				return           # (not his turn: the same walk is tried again next tick)
			if _climb_out(a):
				return
	if path == null and t.k == "shelter":
		drop_bed(a)              # can't get there: huddle where you are until the call ends
		t.w = true
		return
	if path != null and t.k == "gather" and t.s == "go" and not _rock_home(a, path):
		path = null              # rock-home: a way there and none back: as if there were no way there
	if path == null:
		if orders != null:
			orders.unreachable(self, a)    # lane orders: drop an ordered target nobody can reach
		_mark_unreachable(a)
		if t.k == "gather" and t.s == "go":
			var b = building(t.b)
			if b != null:
				b.skip.append([t.t, -world_mark()])     # simfix4: until the world changes (see _find_gather)
			elif t.b == 0 and t.has("co") and cit_host != null:
				cit_host.skip_commons(t.t, tick + SKIP_TICKS)
		elif t.k == "haul" and t.s == "src" and int(t.from) == -2:
			ground.mark_skip(self, t.g)            # lane hauling: nobody can reach that pile for a while
		elif t.k == "arm":
			a["ask"] = [int(t.j), tick + Defs.UNREACH_RETRY_TICKS]   # defences H9: this colonist skips that piece
		elif t.k == "wupg":
			a["ask"] = [int(t.b), tick + Defs.UNREACH_RETRY_TICKS]   # v0.2.1 L11: same for an upgrade
		elif t.k == "herd" and t.s == "go":
			var b = building(t.b)
			if b != null:
				b.skip.append([-int(t.c), tick + SKIP_TICKS])
			var gz = creatures.by_id(t.c) if creatures != null else null
			if gz != null:
				gz["wall"] = tick + Defs.GRAZER_WALL_TICKS   # QA-2: any ranch skips it; a new herd may spawn
		var pf := int(a.get("pf", 0)) + 1    # v0.2.1 Bug 14: failed searches in a row (the wander pick reads it)
		a["pf"] = pf
		var wander: bool = t.k == "wander"
		_abort(a)
		a.wait = 30
		if wander:
			strand_stats[0] += 1
			if pf > PF_HOME:                 # its walk home failed too: cut off; try again later and later
				a.wait = mini(PF_WAIT_MAX, PF_WAIT * (pf - PF_HOME))
		if shut:
			a.wait = PF_WAIT_MAX
		return
	if a.has("pf"):
		a.erase("pf")                    # a way again: the count starts over
	var tb = _target_building(a)
	if tb != null and int(tb.get("unreach", 0)) != 0:
		tb.unreach = 0                 # a way there again: clear the flag
	if path.is_empty():
		_arrive(a)
	else:
		a.path = path
		t.mv = true

## The building the current leg of a task walks to (null for tiles, creatures, wandering).
func _target_building(a: Dictionary):
	var t: Dictionary = a.task
	match t.k:
		"haul":
			var bid: int = t.from if t.s == "src" else t.to
			return _nearest_storage(a) if bid == 0 else building(bid)
		"build", "mill", "tend", "shelter", "craft", "douse":
			return building(int(t.get("b", t.get("dest", 0))))
		"gather", "farm", "herd":
			return building(t.b) if t.s != "go" else null
		"arm":                                 # army wave 1 (last: perf, army-perf-n1)
			return _nearest_storage(a) if t.s == "src" else null
	return null

## QA-1: a building nobody can walk to (walled in, across water) is flagged (UI hook:
## is_unreachable / building_status) and skipped by planning for UNREACH_RETRY_TICKS, then
## tried again. The colonist keeps what it carries and takes it back (_think_carrying).
## v0.2.3 crew boats: a site on an island outpost's claim with a known (or found) water crossing is not
## unreachable: crews sail there.
func _sail_ok(b: Dictionary) -> bool:
	if op_count() <= 0:
		return false
	var op := CrewSail.isle_of_b(self, b)
	return op != 0 and not CrewSail.crossing(self, op, false).is_empty()

func _mark_unreachable(a: Dictionary) -> void:
	var b = _target_building(a)
	if b != null and b.kind != "crate":
		b.unreach = tick + Defs.UNREACH_RETRY_TICKS

## True while colonists can't reach the building (until a path succeeds again).
func is_unreachable(b: Dictionary) -> bool:
	return int(b.get("unreach", 0)) != 0

func _skip_unreachable(b: Dictionary) -> bool:
	return int(b.get("unreach", 0)) > tick

## One-word status for the UI (QA-1 hooks): "unreachable" (no path for colonists), "storage
## full" (its output has nowhere to go), "nothing in range" (a gatherer with nothing to
## gather), "no fields" (a farm without soil), else "".
func building_status(b: Dictionary) -> String:
	if is_unreachable(b):
		return "unreachable"
	if not b.done:
		return ""
	var s3 := Industry.status(self, b)
	if s3 != "":
		return s3
	var d := def(b.kind)
	if _avail_out_total(b) >= Levels.out_cap(b):
		var room := false
		for r in Defs.RES_COUNT:
			if b.out[r] - b.out_res[r] > 0 and room_for(r) > 0:
				room = true
		if not room:
			return "storage full"
	if d.has("gather") and gather_tiles(b.kind, b.x, b.y) == 0:
		return "unreachable" if gather_count(b.kind, b.x, b.y, false) > 0 else "nothing in range"   # simfix4
	if b.kind == "farm" and b.field.is_empty() and Levels.lv(b) < Levels.FARM_INDOOR:
		return "no fields"
	return ""

func _arrive(a: Dictionary) -> void:
	var t: Dictionary = a.task
	match t.k:
		"haul":
			if t.s == "src":
				_pickup(a)
			else:
				_deliver(a)
		"gather":
			if t.s == "go":
				var p := Defs.key_tile(t.t)
				var cur: int = world.tile(p.x, p.y)
				var g = Defs.GATHER.get(cur)
				if g == null and t.has("dig"):
					g = Defs.DIG.get(cur)              # lane v021-qol2: an ordered dig (never a building's gatherer)
				var b = building(t.b)
				if g == null or (t.b != 0 and (b == null or not def(b.kind).gather.has(cur))):   # b 0 = ordered
					_abort(a)
					return
				t.w = true
				a.work = (int(g[3]) - (Hauling.BUCK_TICKS if cur == T.FOREST else 0)) * 100   # lane hauling: then buck
			else:
				var b = building(t.b)
				if b != null and a.carry >= 0:
					b.out[a.carry] += a.amt
					a.carry = -1
					a.amt = 0
				_end(a)
		"farm":
			if t.s == "go":
				t.w = true
				a.work = (Defs.FARM_HARVEST_TICKS if t.op == "harvest" else Defs.FARM_PLANT_TICKS) * 100
			else:
				var b = building(t.b)
				if b != null and a.carry >= 0:
					b.out[a.carry] += a.amt
					a.carry = -1
					a.amt = 0
				_end(a)
		"build":
			var b = building(t.b)
			if b == null or (not b.has("up") if t.has("up") else b.done):   # LV-B: an upgrade step builds on a done building
				_end(a)
				return
			t.w = true
			a.work = BUILD_SHIFT * 100
		"mill":
			var b = building(t.b)
			var rd: Dictionary = Levels.row(b) if b != null else {}
			var rc: Dictionary = rd.get("recipe", {})
			var bt := Levels.batch_of(rd)   # LV-B2: inputs and outputs x BATCH, the work / SPEED (doc 2.1), as in crafts
			if rc.is_empty() or b.inp[rc["in"]] < int(rc.in_n) * bt:
				_end(a)
				return
			b.inp[rc["in"]] -= int(rc.in_n) * bt
			t.w = true
			if bt > 1:
				t.bt = bt   # the batch this cycle took, so a finish or release after an upgrade matches what went in
			a.work = int(rc.ticks) * 10000 / Levels.speed_of(rd)   # = ticks x 100 at speed 100 (L1 and every pre-levels row)
		"tend":
			if building(t.b) == null:
				_end(a)
				return
			t.w = true
			a.work = (Defs.SHEAR_TICKS if t.op == "shear" else Defs.BUTCHER_TICKS) * 100
		"herd":
			if t.s == "go":
				var c = creatures.by_id(t.c) if creatures != null else null
				if c == null or Defs.tile_dist(_agent_tile(a), Vector2i(c.x / Defs.SUB, c.y / Defs.SUB)) > Defs.RANCH_CAPTURE_REACH:
					_abort(a)
					a.wait = 30
					return
				creatures.list.erase(c)       # it follows the worker home (the view draws it)
				t.s = "back"
			else:
				var b = building(t.b)
				if b != null:
					b.herd += 1
					b.herd_inc -= 1
				_end(a)
		"craft":
			Industry.arrive_craft(self, a)
		"douse":
			var b = building(t.b)
			if b == null or int(b.get("fire", 0)) <= 0:
				_end(a)
				return
			t.w = true
			a.work = Defs.DOUSE_TICKS * 100
		"wander":
			if t.s == "out":                       # lane closed-in: out of the gap: back to work at once
				_end(a)
				return
			_end(a)
			a.wait = WANDER_WAIT + rng.randi_range(0, 60)
		"shelter":
			var b = building(int(t.get("dest", 0)))
			if b == null:
				_release(a)
				return
			a.inside = is_housing_kind(b.kind)
			t.w = true             # stay until the call is over (see _tick_agent)
		"arm":                                 # army wave 1 (last: perf, army-perf-n1)
			if t.s == "src":
				_arm_pickup(a)
			else:
				_arm_deliver(a)
		"wupg":                                # v0.2.1 L11: still ordered -> work; else nothing to do
			var p := Defs.key_tile(int(t.b))
			if walls.upgrade_pending_at(p.x, p.y) < 0 or walls.pid_at(p.x, p.y) != pid:
				_end(a)
				return
			t.w = true
			a.work = WUPG_TICKS * 100

## Where to sit out the night/storm: the shelter we have a place in, else the nearest shelter
## with room, else the nearest campfire (warm, lit), else the nearest storage (cold, dark).
func _refuge(a: Dictionary):
	if a.sh != 0 and building(a.sh) != null:
		return building(a.sh)
	var own_home = cit_host.home_of(a) if cit_host != null else null   # citizens: the family's home first
	if own_home != null:
		return own_home
	var at := _agent_tile(a)
	var best = _refuge_bed(a, at)
	if best != null:
		return best
	var best_d := 1 << 30
	for b in buildings:
		if not b.done or b.kind != "campfire":
			continue
		var d := Defs.tile_dist(at, center(b))
		if d < best_d:
			best = b
			best_d = d
	if best != null:
		return best
	return _nearest_storage(a)

## fs-perf-2: the nearest finished housing with a free bed this colonist may sleep in (first in building
## order on a tie), or null. Same answer as scanning every building, but over a list of housing kept per
## tick, skipping houses already full for this bed count (at dusk every colonist asks at once; at 500
## colonists the full scan was ~47 ms in one tick).
func _refuge_bed(a: Dictionary, at: Vector2i):
	var rf: RefugeList = _rf[Look.on]
	if rf.at != tick or rf.epoch != _bld_epoch or rf.n != buildings.size():
		rf.at = tick
		rf.epoch = _bld_epoch
		rf.n = buildings.size()
		rf.gen = -1
		rf.b.clear()
		rf.beds.resize(0)
		rf.cx.resize(0)
		rf.cy.resize(0)
		rf.id.resize(0)
		for b in buildings:
			if not b.done:
				continue
			var nb := int(Levels.row(b).get("beds", 0))   # LV-B2: a home's beds at its level
			if nb == 0:
				continue
			var cpos := center(b)
			rf.b.append(b)
			rf.beds.append(nb)
			rf.cx.append(cpos.x)
			rf.cy.append(cpos.y)
			rf.id.append(int(b.id))
	var n := rf.b.size()
	if n == 0:
		return null
	_slots_used(int(rf.b[0].id))   # the same once-per-tick recount the full scan's first housing check made
	if rf.gen != _beds_gen:
		rf.gen = _beds_gen
		rf.full.resize(n)
		rf.full.fill(0)
	var best = null
	var best_d := 1 << 30
	var half := Defs.WORLD_W / 2
	# fs-perf-3: distance first. A house no nearer than the best so far cannot win (strict <, earlier house wins a
	# tie) whatever its beds, so its bed count and may_sleep (pure) are not read. Same answer; rf.full is a cache.
	var taken := _beds   # (a getter each: read once)
	var full := rf.full
	var cx := rf.cx
	var cy := rf.cy
	for i in n:
		if full[i] != 0:
			continue
		var dx := posmod(at.x - cx[i], Defs.WORLD_W)
		if dx > half:
			dx -= Defs.WORLD_W
		var d := maxi(absi(dx), absi(at.y - cy[i]))
		if d >= best_d:
			continue
		var b: Dictionary = rf.b[i]
		if not b.done:
			continue
		if int(taken.get(rf.id[i], 0)) >= rf.beds[i]:   # int key, as _slots_used(shelter_id: int) read it
			rf.full[i] = 1
			continue
		if cit_host != null and not cit_host.may_sleep(a, b):
			continue
		best = b
		best_d = d
	return best

func _work(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if t.k == "shelter":
		return                     # sitting it out
	var prod := productivity()
	prod = prod * Industry.work_pct(self, t) / 100   # stage 3: tools, power, wear
	if a.get("ls", 0) == Families.ELDER: prod = prod * Families.ELDER_WORK_PCT / 100   # lane families: elders work slower
	if t.has("cm"): prod = prod * DefsCit.COMMONS_PCT / 100   # citizens: gathering by hand
	if cit_wpct != 100: prod = prod * cit_wpct / 100   # citizens (lane gov-laws): the work-day law
	if pl_work != 100 and PlanetRules.OUTDOOR.has(t.k): prod = prod * pl_work / 100   # lane planet-rules: thin or toxic air
	if cit_jobs: prod = cit_host.work_jobs(a, t, prod)   # citizens v0.2.1 jobs (lane v021-J2): worked ticks, skill, lead engineer
	if t.k == "build":
		var b = building(t.b)
		if t.has("up"):                  # v0.2.4 LV-B: an upgrade step (false: finished, cancelled or burning)
			if not Levels.work_upgrade(self, b, prod):
				_end(a)
				return
		elif b == null or b.done:
			_end(a)
			return
		else:
			b.progress += prod
			if b.progress >= Defs.build_of(b) * 100:
				complete(b)
				_end(a)
				return
	a.work -= prod
	if a.work > 0:
		return
	t.w = false
	match t.k:
		"gather":
			if t.s == "buck":                   # lane hauling: the felled trunk is cut into logs
				_buck_done(a)
				return
			var p := Defs.key_tile(t.t)
			var cur: int = world.tile(p.x, p.y)
			var g = Defs.GATHER.get(cur)
			if g == null and t.has("dig"):
				g = Defs.DIG.get(cur)                  # lane v021-qol2: an ordered dig
			reserved.erase(t.t)
			if g == null:
				_end(a)
				return
			_harvest_tile(p, cur)
			produced[g[0]] += g[1]
			var pit = building(t.b) if int(g[0]) == R.STONE and int(t.b) != 0 else null
			if pit != null and pit.has("noway"):   # rock-path: it cuts stone again, so it may be marked and said anew
				pit.erase("noway")
				if int(pit.get("dry", 0)) == DRY_FAR:
					pit.erase("dry")
			if Hauling.is_ground_res(int(g[0])):   # lane hauling: too big for the hands: it lands on the ground
				var trunk: bool = cur == T.FOREST
				var gk: int = ground.drop(self, Hauling.TRUNK if trunk else int(g[0]), int(g[1]), p, int(t.b),
					Hauling.fall_dir(_agent_tile(a), p))
				t.g = gk
				if trunk:
					ground.reserve(gk, int(g[1]))  # ours to cut: a few more hits
					t.rs = int(g[1])
					t.s = "buck"
					t.w = true
					a.work = Hauling.BUCK_TICKS * 100
				else:
					_take_yield(a)
				return
			a.carry = g[0]
			a.amt = g[1]
			if cit_host != null:
				a.co = cit_host.yield_owner(a)   # citizens: whose goods these are
				a.cl = 0                         # (lane cit1b) new goods: the levy is due when they reach storage
			t.s = "back"
		"farm":
			var p := Defs.key_tile(t.t)
			var cur: int = world.tile(p.x, p.y)
			reserved.erase(t.t)
			match t.op:
				"till":
					# cross-fix a7: the farm may have gone or grown past this field on the way here, or a road been laid
					var fm = building(t.b)
					if TILLABLE.has(cur) and not _dk.has(t.t) and not roads.has(t.t) and fm != null and fm.field.has(t.t):
						world.set_tile(p.x, p.y, T.FARMLAND)
					_end(a)
				"plant":
					if cur == T.FARMLAND:
						world.set_tile(p.x, p.y, T.CROP)
						regrow[t.t] = [tick + (Defs.CROP_GROW_TICKS if crop_pct == 100 else Defs.CROP_GROW_TICKS * 100 / crop_pct), T.CROP, T.RIPE]   # lane sun-l3
					_end(a)
				"harvest":
					if cur != T.RIPE:
						_end(a)
						return
					world.set_tile(p.x, p.y, T.FARMLAND)
					if grows_wheat():
						a.carry = R.WHEAT
						a.amt = Defs.WHEAT_YIELD
					else:
						a.carry = R.FOOD
						a.amt = Defs.CROP_YIELD
					produced[a.carry] += a.amt
					if cit_host != null:
						a.co = cit_host.yield_owner(a)   # (a farm worker's harvest goes to the farm's basket)
						a.cl = 0
					t.s = "back"
		"mill":
			var b = building(t.b)
			if b != null:
				var rc: Dictionary = def(b.kind).recipe   # (a level never changes a recipe, only its batch: t.bt)
				var mn := int(rc.out_n) * int(t.get("bt", 1))
				b.out[rc.out] += mn
				produced[rc.out] += mn
			_end(a)
		"tend":
			var b = building(t.b)
			if b != null:
				var r := R.WOOL if t.op == "shear" else R.MEAT
				var n := Defs.WOOL_PER_SHEAR if t.op == "shear" else Defs.MEAT_PER_SHEEP
				b.out[r] += n
				produced[r] += n
			_end(a)
		"craft":
			Industry.finish_craft(self, a)
		"douse":
			Hazards.douse(self, a, building(t.b))
			_end(a)
		"wupg":
			_wupg_finish(a)
		"haul":                                # lane hauling: a trunk cut where it lay; now pick the logs up
			if t.get("buck", false):
				t.buck = false
				ground.buck(int(t.g))
				ground.pickup(self, a)
			else:
				_end(a)
		_:
			_end(a)   # build shift over: re-think (keeps building if still the top job)

## Farms grow wheat while a mill is staffed (finished, with workers) and the colony holds less than
## WHEAT_TARGET wheat; otherwise food. Decided at each harvest.
func grows_wheat() -> bool:
	if stock[R.WHEAT] >= Defs.WHEAT_TARGET:
		return false
	for b in buildings:
		if b.done and b.workers > 0 and b.kind == "mill":
			return true   # QA-2: a staffed mill alone (bread was never made: the bakery came 10th)
	return false

## A gatherable tile was used up: change it and schedule regrowth where it applies.
func _harvest_tile(p: Vector2i, cur: int) -> void:
	var g: Array = Defs.GATHER[cur] if Defs.GATHER.has(cur) else Defs.DIG[cur]   # lane v021-qol2: or a stump dug out
	world.set_tile(p.x, p.y, g[2])
	var tk := Defs.tkey(p.x, p.y)
	if cur == T.STUMP:
		regrow.erase(tk)                       # lane v021-qol2: dug out: no tree grows back there
	elif cur == T.BUSH:
		regrow[tk] = [tick + Defs.BUSH_REGROW_TICKS, T.BUSH_PICKED, T.BUSH]
	elif cur == T.FOREST:
		regrow[tk] = [tick + Defs.STUMP_REGROW_TICKS, T.STUMP, T.FOREST]

## The hero gathered a tile by hand: changes the tile and returns the yield [res, n] (stage 2:
## the Sim puts it in the hero's pack, not the stockpile). [] if nothing there.
## Lane hauling: trees, rock and boulders land on the ground instead (a trunk falling away from `from`, stone
## chunks) and this returns [] (Sim._tick_hero_gather goes on to cut the trunk and pick the pile up).
func hero_harvest(p: Vector2i, from: Vector2i = Vector2i(-1, -1)) -> Array:
	var cur: int = world.tile(p.x, p.y)
	var g = Defs.GATHER.get(cur, Defs.DIG.get(cur))   # lane v021-qol2: the hero digs stumps out too
	if g == null:
		return []
	var tk := Defs.tkey(p.x, p.y)
	if reserved.has(tk):
		_drop_task_on_tile(tk)
	_harvest_tile(p, cur)
	produced[g[0]] += int(g[1])
	if Hauling.is_ground_res(int(g[0])):
		ground.drop(self, Hauling.TRUNK if cur == T.FOREST else int(g[0]), int(g[1]), p, 0,
			Hauling.fall_dir(from if from.x >= 0 else p, p))
		return []
	return [int(g[0]), int(g[1])]

## Lane hauling: what a gatherer just cut or mined lies at task.g. Ordered people (b 0) pick it up by hand
## and carry it to storage as before (Orders: "haul it as normal"); workers leave it on the ground as their
## building's output (they haul it at OUTPUT_CAP; idle colonists haul it any time).
func _take_yield(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var gk: int = int(t.get("g", -1))
	var gp = ground.get_pile(gk)
	if int(t.b) != 0 or gp == null:
		_end(a)
		return
	var r := Hauling.res_of(int(gp[Hauling.K]))
	var got := ground.take(gk, mini(Defs.CARRY_MAX, ground.free_units(gk)))
	if got <= 0:
		_end(a)
		return
	a.carry = r
	a.amt = got
	if cit_host != null:
		a.co = cit_host.yield_owner(a)
		a.cl = 0
	t.s = "back"

## Lane hauling: a gatherer finished cutting its felled trunk into logs.
func _buck_done(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var gk: int = int(t.get("g", -1))
	ground.unreserve(gk, int(t.get("rs", 0)))
	t.rs = 0
	t.s = "cut"
	ground.buck(gk)
	_take_yield(a)

func _pickup(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if int(t.from) == -2:                      # lane hauling: off the ground; a trunk is cut into logs first
		var gp = ground.get_pile(int(t.g))
		if t.get("buck", false) and gp != null and int(gp[Hauling.K]) == Hauling.TRUNK:
			t.w = true
			a.work = Hauling.BUCK_TICKS * 100
			return
		ground.pickup(self, a)
		return
	var r: int = t.r
	var n: int = t.n
	var take := 0
	if t.from == 0:
		take = mini(n, stock[r])
		stock_reserved[r] -= n
		if cit != null:                  # citizens: the destination's owner pays from its share
			var dst = building(t.to)
			a.co = int(dst.get("own", 0)) if dst != null else 0
			a.cl = 1                         # (lane cit1b) out of the owner's claim: levy already paid
			take = cit.take(a.co, r, take)
		stock[r] -= take
	elif t.has("osrc"):                    # v0.2.3 outposts (lane out-colony): a porter's load from the outpost store
		take = Outp.store_take(self, int(t.from), r, n)
		if cit != null:                  # citizens: the store's goods are its outpost's owner's (0 = public), like a
			var ob = building(int(t.from))   # building's output; new goods, so the levy is paid on delivery
			a.co = int(ob.get("own", 0)) if ob != null else 0
			a.cl = 0
	else:
		var b = building(t.from)
		if b != null:
			take = mini(n, b.out[r])
			b.out_res[r] -= n
			b.out[r] -= take
			if cit != null:
				a.co = int(b.get("own", 0))   # citizens: a building's output is its owner's
				a.cl = 0
	t.from = -1                     # source settled
	if take < n:
		_unreserve_dest(t, n - take)
		t.n = take
	if take <= 0:
		_end(a)
		return
	a.carry = r
	a.amt = take
	t.s = "dst"

func _deliver(a: Dictionary) -> void:
	var t: Dictionary = a.task
	var r: int = t.r
	var put := mini(a.amt, int(t.n))   # a partial load (QA-1) drops t.n and keeps the rest
	if t.has("port"):   # v0.2.3 transport (API.md 6): an outpost dock's buffer, not stock (what does not fit stays in hand)
		var tr = port_host.transport if port_host != null else null
		put = tr.buffer_add(port_host, int(t.port), r, put) if tr != null else 0
	elif t.has("ost"):   # v0.2.3 outposts (lane out-colony): into the outpost's store (what does not fit stays in hand)
		put = Outp.store_add(self, int(t.ost), r, put)
	elif t.has("up"):    # v0.2.4 LV-B: an upgrade step's goods (gone: the release already put them back)
		var ub = building(t.to)
		if ub == null or not ub.has("up"):
			_end(a)
			return
		ub.up_dl[r] += put
		ub.up_inc[r] -= t.n
	elif t.to == 0:
		stock[r] += put
		storage_incoming -= t.n
		if cit != null:
			_credit_load(a, r, put)   # citizens: credited to the goods' owner (levy to the public once)
	else:
		var b = building(t.to)
		if b == null:
			_end(a)
			return
		if b.done:
			b.inp[r] += put
			b.inp_inc[r] -= t.n
		else:
			b.delivered[r] += put
			b.incoming[r] -= t.n
	a.amt -= put
	if a.amt <= 0:
		a.carry = -1
		a.amt = 0
	_end(a)

func _unreserve_dest(t: Dictionary, n: int) -> void:
	if t.has("port") or t.has("ost"):   # v0.2.3 transport / outposts: an outpost buffer or store holds no reservation
		return
	if t.has("up"):                     # v0.2.4 LV-B: an upgrade step's goods on the way
		var ub = building(t.to)
		if ub != null and ub.has("up"):
			ub.up_inc[t.r] -= n
		return
	if t.to == 0:
		storage_incoming -= n
		return
	var b = building(t.to)
	if b == null:
		return
	if b.done:
		b.inp_inc[t.r] -= n
	else:
		b.incoming[t.r] -= n

## Undo every reservation the current task holds; the agent keeps whatever it carries.
func _release(a: Dictionary) -> void:
	var t: Dictionary = a.task
	if not t.is_empty():
		match t.k:
			"haul":
				if t.s == "src" and t.from != -1:
					if t.from == 0:
						stock_reserved[t.r] -= t.n
					elif t.from == -2:
						ground.unreserve(int(t.g), int(t.get("rs", 0)))   # lane hauling
					elif t.has("osrc"):
						pass                       # v0.2.3 outposts: the store holds no reservation
					else:
						var b = building(t.from)
						if b != null:
							b.out_res[t.r] -= t.n
				_unreserve_dest(t, t.n)
			"gather", "farm":
				if t.has("t") and reserved.get(t.t, -1) == a.id:
					reserved.erase(t.t)
				if t.get("s", "") == "buck":
					ground.unreserve(int(t.g), int(t.get("rs", 0)))   # lane hauling: the trunk waits for anyone
			"mill":
				if t.get("w", false):
					var b = building(t.b)
					if b != null:
						var rc: Dictionary = def(b.kind).recipe
						b.inp[rc["in"]] += int(rc.in_n) * int(t.get("bt", 1))   # LV-B2: the batch it took
			"tend":
				var b = building(t.b)
				if b != null:
					if t.op == "shear":
						b.fleece += 1
					else:
						b.herd += 1
			"herd":
				var b = building(t.b)
				if b != null:
					b.herd_inc -= 1
				if t.s == "go":
					var c = creatures.by_id(t.c) if creatures != null else null
					if c != null and int(c.get("held", 0)) == a.id:
						c.held = 0
				elif creatures != null:
					var g: Dictionary = creatures.spawn(Defs.Creature.GRAZER, _agent_tile(a))   # it wanders off
					g.t = 45
			"craft":
				Industry.release_craft(self, a)
			"shelter":
				move_bed(a, 0 if cit_host == null else int(cit_host.home_bid(a)))   # citizens: a family keeps its own home
				a.inside = false
			"arm":                                 # army wave 1 (defences H9 / supply H5): death, recruit, a dropped job (last: perf)
				if t.has("it"):
					_arm_refund(t, int(t.n))       # v0.2.1 L11: armoury goods carried go back
				elif t.s == "src":
					stock_reserved[int(t.r)] -= int(t.n)
				_arm_unclaim(t, int(a.id))
	_end(a)

func _abort(a: Dictionary) -> void:
	_release(a)

func _end(a: Dictionary) -> void:
	a.task = {}
	a.path = []
	a.work = 0

## Someone else took this tile (hero, a footprint): the agent working it gives up.
func _drop_task_on_tile(tk: int) -> void:
	var id: int = reserved[tk]
	for a in agents:
		if a.id == id:
			_release(a)
			return
	reserved.erase(tk)

## Lane v021-nostore (v0.2.1 hotfix): storage has no room for a ground good (the Storage burned down and the crate is
## full, or no store at all) while a Storage / Warehouse site still needs it: the store site colonist `a` may carry
## resource r straight to (first in building order: deterministic), else null. Store sites only, so the colony builds
## its way back to storage room first; every other site waits for stock as before. Called only when room_for(r) is 0.
func store_site_for(a: Dictionary, r: int):
	if not _any_store_site():
		return null
	var cit_on := cit_host != null
	for b in buildings:
		if b.done or _store_of(b.kind) <= 0 or _skip_unreachable(b) or (cit_on and not cit_host.may_site(a, b)):
			continue
		if site_short(b, r) > 0:
			return b
	return null

## Lane v021-nostore: bit r set = a store site `a` may supply still needs ground good r (0 = none: nothing to carry).
func store_site_need(a: Dictionary) -> int:
	if not _any_store_site():
		return 0
	var cit_on := cit_host != null
	var m := 0
	for b in buildings:
		if b.done or _store_of(b.kind) <= 0 or _skip_unreachable(b) or (cit_on and not cit_host.may_site(a, b)):
			continue
		for r in Hauling.GROUND_RES:
			if site_short(b, r) > 0:
				m |= 1 << int(r)
	return m

## Lane v021-nostore: units of r site `b` still waits for (cost - delivered - on its way).
func site_short(b: Dictionary, r: int) -> int:
	return maxi(0, int(def(b.kind).cost[r]) - int(b.delivered[r]) - int(b.incoming[r]))

## Lane v021-nostore: true while any Storage / Warehouse (any "store" kind) is still a site. Memoised inside step()'s
## agent loop (_ss_memo, cleared by _bld_changed): one walk per tick at most, and only on the
## no-room path.
func _any_store_site() -> bool:
	if _cap_live and _ss_memo >= 0:
		return _ss_memo == 1
	var v := 0
	for b in buildings:
		if not b.done and _store_of(b.kind) > 0:
			v = 1
			break
	if _cap_live:
		_ss_memo = v
	return v == 1

# --- v0.2.3 outposts: work in a claim (lane out-colony; design rules 4-8) -----------------------------------------
# Gatherers whose building stands in an own claim (outside the home square) deliver to that outpost's store
# (Outposts.store_add), never to home stock; idle colonists never carry a claim's goods home. The outpost's worker
# slots are porters: a load from the store (Outposts.store_take, the normal carry amount) walked to the nearest home
# storage. Rations need nothing here: meals come out of colony stock (_tick_food), wherever the eater stands. Walks
# to or from a claim longer than FAR_D tiles get a bigger path search that counts as several of the tick's
# PATHS_PER_TICK. Every hook is one int test (op_count() == 0) in a world without outposts.

const FAR_D := 40                # tiles: a longer walk with an end outside the home square gets a bigger search
const FAR_W_MAX := 4             # ... at most this many Pathfind.MAX_EXPAND (and as many of the tick's searches)

## Outpost rows of this colony (blueprints too); 0 in every world without one.
func op_count() -> int:
	if _op_n < 0:
		var n := 0
		for b in buildings:
			if b.kind == Outp.KIND:
				n += 1
		_op_n = n
	return _op_n

func _op_reset() -> void:
	_op_n = -1
	_opc.clear()

## Lane kept-fix: b's lot moved (sim/levels.gd _grow, _shrink), so its centre may be off the claim or on it now.
func claim_forget(b: Dictionary) -> void:
	_opc.erase(b.id)

## bid of the outpost whose claim holds building b's centre when b stands outside the home square; else 0 (the
## outpost itself is 0: it is the store, not a gatherer).
func claim_op(b: Dictionary) -> int:
	if op_count() == 0 or b.kind == Outp.KIND:
		return 0
	var v = _opc.get(b.id)
	if v == null:
		v = claim_op_at(center(b))
		_opc[b.id] = v
	return v

## bid of the own outpost whose claim holds tile t when t is outside the home square; else 0.
func claim_op_at(t: Vector2i) -> int:
	if op_count() == 0:
		return 0
	var w := Vector2i(posmod(t.x, Defs.WORLD_W), t.y)
	if Defs.tile_dist(w, home) <= Defs.COLONY_RADIUS:
		return 0
	return maxi(0, Outp.outpost_at(self, w))

## Units waiting in outpost `bid`'s store (all goods). The UI's "At outpost: N".
func op_stored(bid: int) -> int:
	var n := 0
	var st: Dictionary = Outp.store_of(self, bid)
	for r in Defs.RES_COUNT:
		n += int(st.get(r, 0))
	return n

## Goods in every outpost store of this colony (not yet stock: rule 5).
func op_stored_total() -> int:
	if op_count() == 0:
		return 0
	var n := 0
	for b in buildings:
		if b.kind == Outp.KIND:
			n += op_stored(b.id)
	return n

## A porter (a worker of outpost b): the biggest pile in the store that home storage has room for (ties: lower good
## id), a carry-load at most, to the nearest home storage. From afar it waits for half a load, so a walk is worth it.
func _think_porter(a: Dictionary, b: Dictionary) -> void:
	if not b.done:
		a.wait = 60
		return
	var st: Dictionary = Outp.store_of(self, b.id)
	var cap := Hauling.carry_cap(self, a)
	var best_r := -1
	var best_n := 0
	for r in Defs.RES_COUNT:
		var n := mini(int(st.get(r, 0)), room_for(r))
		if n > best_n:
			best_r = r
			best_n = n
	var near := Defs.tile_dist(_agent_tile(a), center(b)) <= 8
	if best_r < 0 or (not near and best_n < maxi(1, cap / 2)):
		a.wait = 60
		return
	var n := mini(cap, best_n)
	storage_incoming += n
	a.task = {"k": "haul", "s": "src", "from": b.id, "to": 0, "r": best_r, "n": n, "osrc": b.id}

## Path search weight of a walk from `me` to `aim`: 1 (the normal search) unless the walk is longer than FAR_D and
## leaves the home square at either end (only ever true with outposts), then up to FAR_W_MAX.
func _far_weight(me: Vector2i, aim: Vector2i) -> int:
	var d := Defs.tile_dist(me, aim)
	if d <= FAR_D:
		return 1
	if Defs.tile_dist(Vector2i(posmod(me.x, Defs.WORLD_W), me.y), home) <= Defs.COLONY_RADIUS \
			and Defs.tile_dist(Vector2i(posmod(aim.x, Defs.WORLD_W), aim.y), home) <= Defs.COLONY_RADIUS:
		return 1
	return mini(FAR_W_MAX, 1 + d / FAR_D)

func _nearest_storage(a: Dictionary):
	var best = null
	var best_d := 1 << 30
	var at := _agent_tile(a)
	for b in buildings:
		if b.done and def(b.kind).has("store"):
			var d := Defs.tile_dist(at, center(b))
			if _skip_unreachable(b):
				d += 1 << 20               # unreachable storage: only if there is no other
			if d < best_d:
				best = b
				best_d = d
	# v0.2.2 storage (lane v022-storage, default 1): a load's owner family keeps its goods in its own / rented stores
	# first, when one is reachable and not far past the nearest (storage.gd NEAR_EXTRA). Jobs off: no registry.
	var co: int = int(a.get("co", 0))
	if co > 0 and best != null and best_d < (1 << 20) and cit != null and cit.hh.stores != null and not cit.chartered \
			and not cit.hh.stores.bid.is_empty():
		var mine: PackedInt32Array = cit.hh.stores.pref_of(co)
		var lim: int = best_d + 16
		var pick = null
		for id in mine:
			var sb = building(id)
			if sb == null or not sb.done or _skip_unreachable(sb):
				continue
			var d2 := Defs.tile_dist(at, center(sb))
			if d2 <= lim:
				pick = sb
				lim = d2
		if pick != null:
			return pick
	return best

## Passable tiles touching a building's footprint (where colonists stand to use it).
func _ring_goals(b: Dictionary) -> Dictionary:
	var out := {}
	for oy in range(-1, b.h + 1):
		for ox in range(-1, b.w + 1):
			if ox >= 0 and ox < b.w and oy >= 0 and oy < b.h:
				continue
			if world.passable(b.x + ox, b.y + oy):
				out[Defs.tkey(b.x + ox, b.y + oy)] = true
	return out

## Tiles to stand on to work a resource tile: its neighbours (and itself if walkable).
func _tile_goals(p: Vector2i, include_self: bool) -> Dictionary:
	var out := {}
	for oy in range(-1, 2):
		for ox in range(-1, 2):
			if (ox == 0 and oy == 0) and not include_self:
				continue
			if world.passable(p.x + ox, p.y + oy):
				out[Defs.tkey(p.x + ox, p.y + oy)] = true
	return out

## Square-ring offsets out to radius, nearest first (Chebyshev, then Euclidean, then y, x).
static func _rings(radius: int) -> Array:
	if _ring_cache.is_empty():
		var all: Array = []
		for oy in range(-20, 21):
			for ox in range(-20, 21):
				all.append(Vector2i(ox, oy))
		all.sort_custom(func(p, q):
			var cp := maxi(absi(p.x), absi(p.y))
			var cq := maxi(absi(q.x), absi(q.y))
			if cp != cq: return cp < cq
			var ep: int = p.x * p.x + p.y * p.y
			var eq: int = q.x * q.x + q.y * q.y
			if ep != eq: return ep < eq
			if p.y != q.y: return p.y < q.y
			return p.x < q.x)
		_ring_cache = all
	var got = _ring_sl.get(radius)       # perf5: one slice per radius (callers only read it)
	if got == null:
		var n := (2 * radius + 1) * (2 * radius + 1)
		got = _ring_cache.slice(0, mini(n, _ring_cache.size()))
		_ring_sl[radius] = got
	return got

# --- Stage 3 (lane s3sim) ------------------------------------------------------------------

## Once a second: power (writes `pw`, burns fuel), hazards (fire, wear), auto-assign.
func _tick_s3() -> void:
	var run := Industry.running(self)
	var gens: Dictionary = power.tick_second(self, run)
	Hazards.tick_second(self, run, gens)
	_tick_rock()
	_tick_ways()
	if auto_assign and tick % Defs.AUTO_ASSIGN_TICKS == 0:
		Automation.tick(self)

## Units left in a deposit (0 = used up or no such deposit).
func deposit_left(id: int) -> int:
	if id < 0:
		return 0
	var d: Dictionary = world.deposit(id)
	if d.is_empty():
		return 0
	return maxi(0, int(d.amount) - int(mined.get(id, 0)))

func is_road(x: int, y: int) -> bool:
	return roads.has(Defs.tkey(x, y))

func _takes_input(b: Dictionary, r: int) -> bool:
	for e in Automation.inputs(b):
		if int(e[0]) == r:
			return true
	return false

static func _sorted_keys(d: Dictionary) -> Array:
	var k: Array = d.keys()
	k.sort()
	return k

static func _pairs(d: Dictionary) -> Array:
	var out: Array = []
	for k in _sorted_keys(d):
		out.append([k, d[k]])
	return out

# --- Save / hash ----------------------------------------------------------------------

## lend: see Sim.to_dict.
func to_dict(lend := false) -> Dictionary:
	var rg: Array = []
	for k in regrow:
		rg.append([k, regrow[k][0], regrow[k][1], regrow[k][2]])
	var rs: Array = []
	for k in reserved:
		rs.append([k, reserved[k]])
	var out := {
		"stock": stock.duplicate(), "stock_reserved": stock_reserved.duplicate(),
		"storage_incoming": storage_incoming, "buildings": buildings if lend else buildings.duplicate(true),
		"agents": agents if lend else agents.duplicate(true), "next_id": next_id, "home": [home.x, home.y],
		"regrow": rg, "reserved": rs, "eat_timer": eat_timer, "hunger": hunger,
		"produced": produced.duplicate(), "growth": growth, "meal_credit": meal_credit,
		"tech": tech.to_dict(), "roads": _sorted_keys(roads), "mined": _pairs(mined), "auto_assign": auto_assign,
	}
	if walls.n > 0 or walls.nav_version != 0 or walls.broken != 0:
		out["walls"] = walls.to_dict()   # army wave 1 (optional key: absent = never had a wall)
	if mil != null and not mil.is_empty():
		out["mil"] = mil.to_dict()                    # army barracks B5 (optional key: absent = no soldiers)
	if arms != null and not arms.is_empty():
		out["arms"] = arms.to_save()                  # v0.2.1 L5 (optional key: absent = empty armoury)
	if arms_market != null and not arms_market.is_empty():
		out["arms_market"] = arms_market.to_save()    # v0.2.1 L5 (optional key: absent = empty market)
	if not works_ask.is_empty():
		out["works_ask"] = works_ask.duplicate(true)  # v0.3.1 (optional key: absent = the town asks for none of the three)
	if not rock.is_empty():
		out["rock"] = rock.duplicate(true)                # stone-dry (optional key: absent = rock enough near home)
	if not ways.is_empty():
		out["ways"] = ways.duplicate(true)                # coal-way (optional key: absent = coal enough near home)
	if relief > 0:
		out["relief"] = relief                        # v0.3.1 away (optional key: absent = someone lives here)
	if sandbox:
		out["sandbox"] = {"instant": instant_build}   # lane sandbox (optional key)
	if econ != null and econ.chartered():
		out["econ"] = econ.to_dict()                  # stage 4 (optional key: absent = unchartered)
	return out

## Parts of a saved colony that load themselves from the raw dictionary (from_dict): casting them here was wasted work.
const RAW_PARTS := {"econ": 1, "mil": 1, "arms": 1, "arms_market": 1}

## keep_blocked (MP-CORE): leave the other colonies' footprints in world.blocked (Sim loads players >= 1 this way),
## keep the world's id counter at least this save's (`next_id` is the world's), and leave the world's change log to
## the others, only moving its numbers past every stamp they hold (this colony's footprints arrive unlogged).
## false: today's load exactly (footprints, id counter and log reset to this colony's).
func from_dict(d0: Dictionary, keep_blocked := false) -> void:
	var d := {}
	for k in d0:
		if not RAW_PARTS.has(k):
			d[k] = _ints(d0[k])
	stock = _pad(d.stock)
	stock_reserved = _pad(d.stock_reserved)
	storage_incoming = d.storage_incoming
	walls = Walls.new()
	if d.has("walls"):
		walls.load_dict(d["walls"])   # army wave 1 (the Sim puts the pieces back in world.blocked once every colony loaded)
	mil = ColonyArmy.load_from(d0.get("mil", {}))   # army barracks B5 (absent = null: old saves load)
	ColonyArmy.arms_load(self, d0.get("arms", {}), d0.get("arms_market", {}))   # v0.2.1 L5 (absent = empty)
	works_ask = d.works_ask if typeof(d.get("works_ask")) == TYPE_DICTIONARY else {}   # absent in a v0.3.0 save: the day starts now
	rock = d.rock if typeof(d.get("rock")) == TYPE_DICTIONARY else {}
	ways = d.ways if typeof(d.get("ways")) == TYPE_DICTIONARY else {}
	buildings = d.buildings
	_bld_changed()
	agents = d.agents
	if keep_blocked:
		world.next_id = maxi(world.next_id, int(d.next_id))
	else:
		next_id = d.next_id
	home = Vector2i(d.home[0], d.home[1])
	regrow.clear()
	for e in d.regrow:
		regrow[e[0]] = [e[1], e[2], e[3]]
	reserved.clear()
	for e in d.reserved:
		reserved[e[0]] = e[1]
	eat_timer = d.eat_timer
	hunger = d.hunger
	produced = _pad(d.produced)
	growth = int(d.get("growth", 0))
	relief = int(d.get("relief", 0))
	meal_credit = int(d.get("meal_credit", 0))
	# v5 (stage 3): older saves start with nothing researched, no roads, nothing mined.
	tech = Tech.new()
	tech.levels_switch_on()             # v0.2.4 LV-B: before from_dict, so saved LEVELS_NODES research loads
	tech.from_dict(d.tech if typeof(d.get("tech")) == TYPE_DICTIONARY else {})
	roads.clear()
	for k in d.get("roads", []):
		roads[int(k)] = 1
	mined.clear()
	for e in d.get("mined", []):
		mined[int(e[0])] = int(e[1])
	auto_assign = bool(d.get("auto_assign", false))
	sandbox = typeof(d.get("sandbox")) == TYPE_DICTIONARY        # lane sandbox: absent = survival
	instant_build = bool(d["sandbox"].get("instant", true)) if sandbox else true
	econ = null                                                  # stage 4: absent = unchartered
	if typeof(d0.get("econ")) == TYPE_DICTIONARY:
		econ = Econ.new()
		econ.from_dict(d0["econ"])
	tech.chartered = econ != null and econ.chartered()           # v0.2.4 LV-B: the setter ran before from_dict
	_upg.clear()                                                 # v0.2.4 LV-B: upgrading buildings (ids ascending)
	for a in agents:
		a.merge(_agent_v3(), false)     # v2 saves: colonists come back healthy and outside
	for b in buildings:                 # v3 saves: 4-long resource arrays -> RES_COUNT
		for f in ["delivered", "incoming", "out", "out_res", "inp", "inp_inc"]:
			b[f] = _pad(b[f])
		if b.has("up"):                 # v0.2.4 LV-B: an upgrade mid-step
			b.up_dl = _pad(b.up_dl)
			b.up_inc = _pad(b.up_inc)
			_upg.append(int(b.id))
		if b.kind == "ranch":
			b.merge(_ranch_fields(), false)
	_upg.sort()
	_beds_tick = -1
	for rf in _rf:
		rf.at = -1              # fs-perf-2: _refuge's housing list rebuilds
	_reach_memo.clear()
	_sum_memo.clear()
	if keep_blocked:
		_set_chg_base(_chg_base + _chg.size() + 1)   # every stamp the other colonies hold is now stale (recomputed)
	_chg.clear()                                 # today's reset (the change number base kept; in place, the world's)
	_by_id.clear()
	if not keep_blocked:
		world.blocked.clear()
		world.decks.clear()
	for b in buildings:
		_by_id[b.id] = b
		if b.has("ax") and not Bridges.occupies(b):   # v0.2.2: a bridge's deck is open ground
			Bridges.mark(world, b, footprint(b))
			continue
		for t in footprint(b):
			world.blocked[t] = b.id
	if not walls.is_empty():                     # defences H10: locked gates stay shut (the Sim re-adds the other pieces)
		for kk in walls.sorted_keys():
			if walls.is_locked(kk % Defs.WORLD_W, kk / Defs.WORLD_W):
				world.blocked[kk] = WALL_BLOCK
	power.refresh(self)
	_bld_changed()         # lane late-fast: again at the end, whatever was asked while half loaded
	Outp.on_loaded(self)   # v0.2.3 outposts: claim cache rebuilt on the next query; store keys back to ints
	_op_reset()            # v0.2.3 outposts (lane out-colony)

## A per-resource Array padded with zeros to RES_COUNT (older saves had fewer resources).
static func _pad(a: Array) -> Array:
	var out: Array = a.duplicate()
	while out.size() < Defs.RES_COUNT:
		out.append(0)
	return out

## JSON turns ints into floats; colony state has no real floats, so cast them all back.
## (Numbers and texts are handled in the loops: a call per value was most of the time.)
static func _ints(v):
	var t := typeof(v)
	if t == TYPE_FLOAT:
		return int(v)
	if t == TYPE_ARRAY:
		var out: Array = []
		for e in v:
			t = typeof(e)
			if t == TYPE_FLOAT:
				out.append(int(e))
			elif t == TYPE_DICTIONARY or t == TYPE_ARRAY:
				out.append(_ints(e))
			else:
				out.append(e)
		return out
	if t == TYPE_DICTIONARY:
		var out := {}
		for k in v:
			var e = v[k]
			t = typeof(e)
			if t == TYPE_FLOAT:
				out[k] = int(e)
			elif t == TYPE_DICTIONARY or t == TYPE_ARRAY:
				out[k] = _ints(e)
			else:
				out[k] = e
		return out
	return v

# --- Stage 4 economy host API (ECON_CONTRACT 3.2; same shape as sim/econ/host_stub.gd) ---------------------------

## Charter input (ECON_CONTRACT 3.1). Every adult colonist works for the camp, so the ones without a building
## (haulers, builders) count as jobs at the crate (contract section 10 item 4); children are dependants.
func econ_charter_input() -> Dictionary:
	var rows: Array = []
	var spare := 0
	for a in agents:
		if int(a.b) == 0 and not a.get("down", false) and Families.can_work(a):
			spare += 1
	for b in buildings:
		var w := int(b.workers) * ECON_SCALE
		var cap := Levels.crew_max(b) * ECON_SCALE
		if b.kind == "crate":
			w += spare * ECON_SCALE
			cap += spare * ECON_SCALE
		var row := {"id": int(b.id), "kind": String(b.kind), "workers": w, "cap": cap, "done": bool(b.done)}
		if cit != null:
			row["own"] = int(b.get("own", 0))   # lane charter-handover: the owning household (0 = public)
			# v0.2.4 merge-cd: the level a family firm may start at (its building's, capped by research; 1 with no
			# ladder) and the cell its building stands on (econ_building_at finds it there: its own NW tile).
			var bk := String(b.kind)
			row["lv"] = clampi(mini(Levels.lv(b), econ_level_max(bk)), 1, 99) if Levels.has_levels(bk) else 1
			row["cell"] = Defs.tkey(int(b.x), int(b.y))
		rows.append(row)
	var reserve := Defs.zeros()
	for r in Defs.FOOD_EAT_ORDER:
		reserve[r] = agents.size() * 2
	var x := {"seed": salted_seed(int(world.gen.seed)), "tick": tick, "difficulty": difficulty,   # MP-CORE: pid 0 = the world seed
		"pop": agents.size() * ECON_SCALE, "beds": housing_capacity() * ECON_SCALE,
		"stock": stock.duplicate(), "reserve": reserve, "buildings": rows}
	if cit != null:
		_cit_charter_input(x)
	return x

## Lane charter-handover (ECON_CONTRACT 3.1a): a citizens town's charter input also carries "households"
## [{hid, members, claims[RES]}] (ascending hid; a market day's escrow counts as its family's goods, or its heir's) and "public_stock"
## (the public stores' share of stock). Absent in every other world.
func _cit_charter_input(x: Dictionary) -> void:
	var cz = cit
	var esc := {}
	if int(cz._mk_state) != 0:
		for i in cz._mk_ids.size():
			var o: int = cz._mk_owner(int(cz._mk_ids[i]))
			if not esc.has(o):
				esc[o] = []
			esc[o].append(i)
	var hhs: Array = []
	for h in cz.hh.ids():
		var cl: Array = []
		for r in Defs.RES_COUNT:
			var v: int = int(cz.hh.claim(h, r))
			for i in esc.get(int(h), []):
				v += int(cz._mk_escrow[int(i) * Defs.RES_COUNT + r])
			cl.append(v)
		hhs.append({"hid": int(h), "members": cz.hh.members[h].size(), "claims": cl})
	x["households"] = hhs
	x["public_stock"] = Array(cz.pub)

func econ_stock(r: int) -> int:
	if cit != null and cit.chartered and r >= 0 and r < stock.size():
		return int(cit.public_stock(r))      # lane econ-owed: the families' own food is not the state's to sell
	return int(stock[r]) if r >= 0 and r < stock.size() else 0

func econ_remove(r: int, n: int) -> int:
	if r < 0 or r >= stock.size() or n <= 0:
		return 0
	return withdraw(r, n)

func econ_add(r: int, n: int) -> int:
	if r < 0 or r >= stock.size() or n <= 0:
		return 0
	return deposit(r, n)

## Lane fs-fix-econ #1 (R7): units of resource r the state office's purchases can land in storage now (deposit's
## room): the office buys no more than that, so goods it cannot store never go back on sale to be bought again.
func econ_room(_r: int) -> int:
	return maxi(0, storage_free())

## Lane fs-fix-econ #3: citizens per colonist when the households' meal purchases land here (a chartered citizens
## town: the food the families pay for lands in storage as their own, econ_pantry); 0 = no physical bridge.
func econ_meal_scale() -> int:
	return ECON_SCALE if cit_host != null and cit != null and cit.chartered else 0

## Lane econ-owed: the families' own food (Citizens.pantry_gap, pantry_add) in a chartered citizens town; else null.
func econ_pantry() -> Object:
	return cit if econ_meal_scale() > 0 else null

## Lane fs-fix-econ #1 (R7): units of resource r the public works want on hand (HostColony.build_want: one building's
## worth plus the open public sites' need) in a chartered citizens town; 0 otherwise. The state office buys up to it.
func econ_build_want(r: int) -> int:
	return int(cit_host.build_want(r)) if cit_host != null else 0

## Lane reserve-cap: one building's worth of resource r alone (HostColony._build_floor).
func econ_build_floor(r: int) -> int:
	return int(cit_host._build_floor(r)) if cit_host != null else 0

## small-5: the reserve of r the town sets itself, by the charter's rule (the charter's inputs, Government.reset_to): two of
## each food a person; of a building material (`bres`) what the public store holds, and one building's worth at least.
func econ_reserve_auto(r: int, bres: bool) -> int:
	var n: int = agents.size() * 2 if Defs.FOOD_EAT_ORDER.has(r) else 0
	return maxi(n, maxi(econ_build_floor(r), int(cit.public_stock(r)))) if bres and cit != null else n

## What the town needs from the market for its own works, per resource; empty when nothing waits (then every other number
## stays what it was). The state office buys up to this. v0.3.1: bricks, concrete and glass for open level ups and for
## sites that take them; the goods of a town kiln, cement works or glassworks that is still a site; and for each of those
## that stands and works, while less is in store than is asked, PLANT_CRAFTS bundles of stone and coal.
## space-plants: with an electronics plant, alloy foundry or launch pad here (built or not), also what every open public
## site still waits for (steel and parts may run out), the rest of the rocket being built, and PLANT_CRAFTS bundles of
## goods for each plant that has not made enough for one pad and one rocket yet (a plant the player sent everyone away
## from asks for nothing). Of what these plants make the town keeps that much too, or the state office sold it away before
## a rocket could use it.
const PLANT_CRAFTS := 30

func econ_works_want() -> PackedInt64Array:
	var out := PackedInt64Array()
	var made := {}                                   # good a space plant here makes -> how much to keep
	var space := false
	var makers: Array = []                           # the town's own kiln, cement works and glassworks, done
	var sites: Array = []                            # and those still being built
	for b in buildings:
		if int(b.get("own", 0)) != 0 or b.has("eo"):
			continue
		if Defs.SPACE_PLANTS.has(b.kind):
			space = true
			made[int(def(b.kind).craft.out)] = 0
		elif b.kind == Pad.KIND:
			space = true
		elif Defs.TOWN_MAKERS.has(b.kind) and not _skip_unreachable(b):
			(makers if b.done else sites).append(b)
	var ups := _ups_want()
	if not space and ups.is_empty() and makers.is_empty() and sites.is_empty():
		return out
	out.resize(Defs.RES_COUNT)
	for r: int in ups:
		out[r] = int(ups[r])
	if space:
		_space_want(out, made)
	else:
		for b in sites:
			_site_want(out, b)
	for b in makers:                                 # last: the glass the electronics plant asks for counts too
		var mc: Dictionary = def(b.kind).craft
		if econ_stock(int(mc.out)) < int(out[int(mc.out)]) and not _sent_home(b):
			for row in mc["ins"]:
				out[int(row[0])] += int(row[1]) * PLANT_CRAFTS
	return out

## What public site b still waits for, without the three goods that _ups_want has counted.
func _site_want(out: PackedInt64Array, b: Dictionary) -> void:
	var cost: Array = Defs.cost_of(b)
	for r in mini(cost.size(), Defs.RES_COUNT):
		if not _works_good(r):
			out[r] += maxi(0, int(cost[r]) - int(b.delivered[r]))

## The space part of econ_works_want: `made` = each good a space plant here makes.
func _space_want(out: PackedInt64Array, made: Dictionary) -> void:
	for k: String in [Pad.KIND] + Defs.SPACE_PLANTS:
		var kc: Array = def(k).cost
		for r in made:
			made[r] = int(made[r]) + int(kc[r])
	# The next ship: the kind on order (of several kinds the most of each good). None on order: a plain rocket, for the
	# kind picked in the panel is known here only once it is ordered.
	var ship := {}
	for b in buildings:
		if b.kind == Pad.KIND and b.done and int(b.get("own", 0)) == 0 and not b.has("eo") and Pad.busy(b):
			_ship_goods(ship, Pad.kind_of(b))
	if ship.is_empty():
		_ship_goods(ship, 0)
	for r in made:
		made[r] = int(made[r]) + int(ship.get(r, 0))
	for b in buildings:
		if int(b.get("own", 0)) != 0 or b.has("eo") or _skip_unreachable(b):
			continue
		if not b.done:
			_site_want(out, b)
		elif b.kind == Pad.KIND and Pad.busy(b):
			for e in Pad.to_go(b):
				out[int(e[0])] += maxi(0, int(e[1]) - int(b.inp[int(e[0])]))
		elif Defs.SPACE_PLANTS.has(b.kind):
			var cr: Dictionary = def(b.kind).craft
			if econ_stock(int(cr.out)) >= int(made[int(cr.out)]) or _sent_home(b):
				continue
			for row in cr["ins"]:
				out[int(row[0])] += int(row[1]) * PLANT_CRAFTS
	for r in made:
		out[r] = maxi(out[r], int(made[r]))

## Into `out` (good -> units): what a ship of `kind` is built of, where that is more than `out` has.
static func _ship_goods(out: Dictionary, kind: int) -> void:
	for e in Pad.parts(kind):
		out[int(e[0])] = maxi(int(out.get(int(e[0]), 0)), int(e[1]))

static func _works_good(r: int) -> bool:
	return r == Defs.Res.BRICKS or r == Defs.Res.CONCRETE or r == Defs.Res.GLASS

## The bricks, concrete and glass that open public level ups and sites still wait for: resource -> units.
func _ups_want() -> Dictionary:
	var out := {}
	for id in _upg:
		var b = building(int(id))
		if b == null or not b.has("up") or int(b.get("own", 0)) != 0 or b.has("eo") or _skip_unreachable(b):
			continue
		_add_works_goods(out, Levels.step_cost(String(b.kind), int(b.up)), b.up_dl)
	for b in buildings:                              # a building placed at level 3 at once, a cement works or glassworks
		if not b.done and int(b.get("own", 0)) == 0 and not b.has("eo") and not _skip_unreachable(b):
			_add_works_goods(out, Defs.cost_of(b), b.delivered)
	return out

static func _add_works_goods(out: Dictionary, cost: Array, got: Array) -> void:
	for kind: String in Defs.TOWN_MAKERS:
		var r := int(Defs.BUILDINGS_LEVELS[kind].craft.out)
		var left: int = (int(cost[r]) if r < cost.size() else 0) - (int(got[r]) if r < got.size() else 0)
		if left > 0:
			out[r] = int(out.get(r, 0)) + left

## Hourly (the state office, `want` = econ_works_want()): since when bricks, concrete and glass are asked for in vain.
## Any that comes in starts the time again; enough in store ends the asking. Once the town may build its own the player
## is told, once for as long as the asking lasts.
const ASK_TOLD := 1          # works_ask[kind][2]: the player was told
const ASK_LEFT := 2          # and: he took the town's own down, so the Works minister leaves it to him
func econ_works_asked(want: PackedInt64Array) -> void:
	for kind: String in Defs.TOWN_MAKERS:
		var r := int(Defs.BUILDINGS_LEVELS[kind].craft.out)
		var have := econ_stock(r)
		if want.is_empty() or int(want[r]) <= have:
			works_ask.erase(kind)
			continue
		if not works_ask.has(kind) or have > int(works_ask[kind][1]):
			works_ask[kind] = [tick, have, int(works_ask[kind][2]) if works_ask.has(kind) else 0]
			continue
		var a: Array = works_ask[kind]
		a[1] = have
		if (int(a[2]) & ASK_TOLD) == 0 and tech.kind_unlocked(kind) and works_refused(kind) == "":
			a[2] = int(a[2]) | ASK_TOLD
			_event("Nobody sells the town any %s. It may build its own %s now." % [
				String(Defs.RES_NAMES[r]).to_lower(), String(Defs.BUILDINGS_LEVELS[kind].name).to_lower()])

## The player cancelled or pulled down public building b: while its good is still asked for, the Works minister builds
## none again (Officials._works_own). The player may at any time.
func _works_dropped(b: Dictionary) -> void:
	var kind := String(b.kind)
	if not Defs.TOWN_MAKERS.has(kind) or int(b.get("own", 0)) != 0 or b.has("eo") or econ == null or not econ.chartered():
		return
	if not works_ask.has(kind):                      # asked for since less than an hour: not noted yet
		var r := int(Defs.BUILDINGS_LEVELS[kind].craft.out)
		var have := econ_stock(r)
		var want := econ_works_want()                # (bricks, concrete and glass: level ups, sites, the space plants)
		if want.is_empty() or int(want[r]) <= have:
			return
		works_ask[kind] = [tick, have, 0]
	works_ask[kind][2] = int(works_ask[kind][2]) | ASK_LEFT

## Why the town may not place a kiln, cement works or glassworks now ("" = it may; every other kind too). One of each.
## Without a charter there are no companies to wait for; with one it may once it has asked for a day and got none, or for
## WORKS_FIRM_DAYS where a company has one (still being built, resting or selling nothing: that can last for months).
func works_refused(kind: String) -> String:
	var st := works_state(kind)
	if st == WORKS_MAY:
		return ""
	if st == WORKS_OURS or st == WORKS_SITE:
		return "your town has one already" if st == WORKS_OURS else "your town is building one already"
	var good := String(Defs.RES_NAMES[int(Defs.BUILDINGS_LEVELS[kind].craft.out)]).to_lower()
	if st == WORKS_FIRM:
		return "a company has one already. If it sells the town no %s for %d days, you can build your own" % [good, WORKS_FIRM_DAYS]
	if st == WORKS_WAIT:
		return "companies build these first. If none sells you %s by tomorrow, you can build your own" % good
	return "companies build these first. Order a building that needs %s: if none sells you any for a day, you can build your own" % good

## The same as a number (the menus and panels look whether it changed). WORKS_ASK = the town does not ask for the good
## yet, WORKS_WAIT = it asks, the day is not over.
const WORKS_MAY := 0
const WORKS_OURS := 1
const WORKS_SITE := 2
const WORKS_FIRM := 3
const WORKS_ASK := 4
const WORKS_WAIT := 5
const WORKS_FIRM_DAYS := 3
func works_state(kind: String) -> int:
	if not Defs.TOWN_MAKERS.has(kind):
		return WORKS_MAY
	for b in buildings:
		if b.kind == kind and int(b.get("own", 0)) == 0 and not b.has("eo"):
			return WORKS_OURS if b.done else WORKS_SITE
	var asked := tick - int(works_ask[kind][0]) if works_ask.has(kind) else -1
	if econ == null or not econ.chartered():
		return WORKS_MAY
	if econ.firms.has_works(kind):
		return WORKS_FIRM if asked < WORKS_FIRM_DAYS * Defs.DAY_TICKS else WORKS_MAY
	if asked < 0:
		return WORKS_ASK
	return WORKS_WAIT if asked < Defs.DAY_TICKS else WORKS_MAY

## The player sent everyone away from public building b: it asks the market for nothing.
func _sent_home(b: Dictionary) -> bool:
	return int(b.workers) <= 0 and (cit_host == null or int(cit_host.held.get(int(b.id), 1)) == 0)

# --- v0.2.4 LV-C: building levels after the charter (ECON_CONTRACT 3.2 level hooks) --------------------------------
# An econ building carries "eo" (the econ owner account; "own" stays the citizens household), "eup" while its firm's
# expansion is under way (the econ's own scaffolding: never "up", which colonists would haul for and `_upg` would
# rebuild on load), and "ab" / "abandoned" once its firm closed or its homes stood empty. All saved with the building.

## Highest level of the Levels kind `kind` research allows now (0: even L1 is locked; a kind with no ladder: 1).
func econ_level_max(kind: String) -> int:
	if not Levels.has_levels(kind):
		return 1
	var best := 0
	for l in range(maxi(1, Levels.min_level(kind)), Levels.max_level(kind) + 1):
		if Levels.level_unlocked(self, kind, l) != "":
			break
		best = l
	return best

## space-open: Defs.SPACE_PLANTS only the town itself builds. Their research opens for the player's rocket, not for companies: the
## first launch pad site makes the town ask for electronics, and a company would answer with a plant of its own.
const TOWN_ONLY := Defs.SPACE_PLANTS

## May companies found a business of this kind here? A sandbox keeps the whole economy.
func econ_may_found(kind: String) -> bool:
	return tech.sandbox or not TOWN_ONLY.has(kind)

## The building on econ cell `cell` (the cell itself, or a lot's centre tile: an L1 2x2 sits in a lot corner), or null.
func econ_building_at(cell: int):
	if cell < 0:
		return null
	var id := int(world.blocked.get(cell, 0))
	if id == 0:
		var p := Defs.key_tile(cell)
		id = int(world.blocked.get(Defs.tkey(p.x + 1, p.y + 1), 0))
	return building(id) if id > 0 else null

## LevelsGrowth.desirability of the building on `cell`, or lot_desirability for an empty lot (a `kind` at `lv`).
func econ_desirability(cell: int, kind: String = "house", lv: int = 1) -> Dictionary:
	var b = econ_building_at(cell)
	if b != null:
		return LevelsGrowth.desirability(self, b)
	var p := Defs.key_tile(cell)
	return LevelsGrowth.lot_desirability(self, p.x, p.y, kind, lv)

## A founding project finished on `cell` (a lot NW tile or a plain tile): a real, finished building of Levels kind
## `kind` at level `lvl`, owned by econ account `owner_acct`. The L1 footprint goes in the lot's first corner with a road
## beside it (else the first that fits); L2+ fills the 3x3 lot. A vacant asset already standing there is re-let instead
## (ab goes, the owner changes). Returns the building id (0: no such map kind, or nowhere to put it).
func econ_place(kind: String, cell: int, owner_acct: int, lvl: int = 1) -> int:
	if cell < 0:
		return 0
	var old = econ_building_at(cell)
	if old != null and old.has("eo"):
		old.eo = owner_acct
		old.erase("ab")
		old.erase("abandoned")
		_beds_tick = -1
		_event("The empty %s has new owners." % Levels.level_name(String(old.kind), Levels.lv(old)).to_lower())
		return int(old.id)
	var fam := Levels.family(kind)
	var top := clampi(lvl, Levels.min_level(kind), maxi(1, Levels.max_level(kind))) if fam != "" else 1
	var base := kind
	var fk := Levels._family_kind(fam, mini(top, 1))
	if fk != "":
		base = fk
	if not Defs.has_kind(base) or Defs.is_town_plant(base):   # a company's works or plant stays off the map
		return 0
	var p := Defs.key_tile(cell)
	var s: Vector2i = def(base).size
	var id := 0
	var spots: Array = []
	for o: Vector2i in [Vector2i(0, 0), Vector2i(3 - s.x, 0), Vector2i(0, 3 - s.y), Vector2i(3 - s.x, 3 - s.y)]:
		if o.x >= 0 and o.y >= 0 and not spots.has(o):
			spots.append(o)
	var pick := Vector2i(-1, -1)
	for road in [true, false]:
		for o: Vector2i in spots:
			var x := p.x + o.x
			var y := p.y + o.y
			if placement_error(base, x, y) != "":
				continue
			if road and not LevelsGrowth._ring_has_road(self, x, y, s.x, s.y):
				continue
			pick = Vector2i(x, y)
			break
		if pick.x >= 0:
			break
	if pick.x < 0:
		return 0
	# place_checked without its crate path search (the economy's builders put it up, not colonists).
	var b := _new_building(base, pick.x, pick.y)
	for t in footprint(b):
		var tp := Defs.key_tile(t)
		world.set_tile(tp.x, tp.y, T.DIRT)
		if reserved.has(t):
			_drop_task_on_tile(t)
	_add_building(b)
	ground.displace(self, footprint(b))
	Industry.on_place(self, b)
	id = int(b.id)
	b.eo = owner_acct
	b.progress = Defs.build_of(b) * 100
	b.done = true
	_bld_changed()
	if top > 1 and fam != "":
		_econ_level(b, top, Vector2i(p.x, p.y))
	_beds_tick = -1
	_bld_changed()
	return id

## Set b to level `to` (family kind or b.lv), growing its lot first when the size changes (at `at` if that fits, else
## Levels.grow_anchor). False when there is no room to grow (nothing changed).
func _econ_level(b: Dictionary, to: int, at: Vector2i = Vector2i(-1, -1)) -> bool:
	var kind := String(b.kind)
	var s := Levels.size(kind, to)
	if s.x != int(b.w) or s.y != int(b.h):
		var a := at
		if a.x < 0 or Levels.grow_error(self, b, a.x, a.y, s) != "":
			a = Levels.grow_anchor(self, b, to)
		if a.x < 0:
			return false
		Levels._grow(self, b, a, s)
		b.erase("up_from")
	var fk := Levels._family_kind(Levels.family(kind), to)
	if fk != "":
		b.kind = fk
		set_lv(b, -1)
	else:
		set_lv(b, to)
	if b.kind == "farm":
		refield(b)
	b.progress = Defs.build_of(b) * 100
	_beds_tick = -1
	_bld_epoch += 1   # v024-carry: fs-perf-2's _refuge housing list rebuilds (beds / lot change with the level)
	if cit != null:
		if String(b.kind) != kind:
			cit.on_building_rekind(int(b.id))
		cit.on_building_level(int(b.id))
	return true

## An econ expansion of the building on `cell` to level `to` was posted: scaffolding ("eup") goes up.
func econ_upgrade_begin(cell: int, owner_acct: int, to: int) -> void:
	var b = econ_building_at(cell)
	if b == null or not Levels.valid_level(String(b.kind), to) or to <= Levels.lv(b):
		return
	if int(b.get("own", 0)) == 0 and not b.has("eo"):
		return                 # rel-fix: a public building on a cell a company still counts as its own
	b.eup = to
	if owner_acct > 0 and int(b.get("own", 0)) == 0:
		b.eo = owner_acct      # (a citizens family's building, grown by its charter firm, stays the family's: no "eo")

## firm-grow-2: can the building on `cell` stand at level `to`? A step that needs a bigger lot needs free ground round
## it; true too when there is nothing to grow. Reads only (Levels.grow_anchor). A hero standing there does not count: he
## moves on, and the finished job waits for him (lot_waits).
func econ_lot_fits(cell: int, to: int) -> bool:
	var b = econ_building_at(cell)
	if b == null or not Levels.valid_level(String(b.kind), to) or to <= Levels.lv(b):
		return true
	var s := Levels.size(String(b.kind), to)
	return (s.x == int(b.w) and s.y == int(b.h)) or Levels.grow_anchor(self, b, to, false).x >= 0

## The expansion on `cell` ended: done -> the building is its new level (the lot grows if it must); else it stays.
## False: it was done, but the ground round it was built up meanwhile, so the building stays as it is.
func econ_upgrade_end(cell: int, done: bool) -> bool:
	var b = econ_building_at(cell)
	if b == null or not b.has("eup"):
		return true
	var to := int(b.eup)
	b.erase("eup")
	if not done or to <= Levels.lv(b):      # firm-grow: a building the state raised meanwhile never goes down
		return true
	var kind := String(b.kind)
	var at := Levels.lv(b)
	if not _econ_level(b, to):
		_event("The %s could not get bigger: there is no room around it." % Levels.level_name(kind, at).to_lower())
		return false
	var bd := Levels.beds(String(b.kind), to)
	_event("The %s is now %s%s." % [Levels.level_name(kind, at).to_lower(), Levels.a_name(String(b.kind), to),
		"" if bd <= 0 else " (%d beds)" % bd])
	return true

## firm-grow: the state paid b's step to level `to`: the company working in it goes to that level too.
func company_level_up(b: Dictionary, to: int) -> void:
	if econ == null:
		return
	var fid := LevelsGrowth.company_of(econ, b)
	if fid >= 0:
		econ.firms.raise_level(fid, to)

## The firm on `cell` closed or its homes stood empty: the building goes dark (no workers), the lot stays claimed.
func econ_abandon(cell: int, _cause: int) -> void:
	var b = econ_building_at(cell)
	if b == null or not b.has("eo"):   # rel-fix: only the economy's own (as econ_demolish), never a public one
		return
	b.ab = tick / Defs.DAY_TICKS
	b.abandoned = true
	b.erase("eup")
	if int(b.workers) > 0:
		for a in agents:
			if int(a.b) == int(b.id):
				a.b = 0
		b.workers = 0
	_beds_tick = -1
	_event("The %s stands empty." % Levels.level_name(String(b.kind), Levels.lv(b)).to_lower())

## An abandoned building on `cell` decayed: pulled down, no refund (no money moves).
func econ_demolish(cell: int, _cause: int) -> void:
	var b = econ_building_at(cell)
	if b == null or not b.has("eo"):
		return
	var nm := Levels.level_name(String(b.kind), Levels.lv(b)).to_lower()
	_remove_building(b)
	note_away("lost")
	_event("The empty %s was pulled down." % nm)

## Beds of every finished, lived-in home (public and private, not abandoned) x ECON_SCALE.
func econ_beds() -> int:
	var n := 0
	for b in buildings:
		if b.done and not b.has("ab"):
			n += int(Levels.row(b).get("beds", 0))
	return n * ECON_SCALE

## Lot test for zoning.pick_site: all nine tiles of the 3x3 lot at `cell` are open, unbuilt ground.
func econ_lot_free(cell: int) -> bool:
	var p := Defs.key_tile(cell)
	for oy in 3:
		for ox in 3:
			var x := p.x + ox
			var y := p.y + oy
			if not Defs.is_passable(world.tile(x, y)) or world.blocked.has(Defs.tkey(x, y)):
				return false
	return true

## Canonical text of the state (sorted keys) for hashing.
func canonical() -> String:
	return JSON.stringify(to_dict(), "", true)

## MP-CORE (hash slices for MP-NET): the keys `to_dict()` writes, sorted (without building it).
func canonical_keys() -> PackedStringArray:
	var k := PackedStringArray(["agents", "auto_assign", "buildings", "eat_timer", "growth", "home", "hunger",
		"meal_credit", "mined", "next_id", "produced", "regrow", "reserved", "roads", "stock", "stock_reserved",
		"storage_incoming", "tech"])
	if relief > 0:
		k.append("relief")
	if sandbox:
		k.append("sandbox")
	if econ != null and econ.chartered():
		k.append("econ")
	if mil != null and not mil.is_empty():
		k.append("mil")
	if arms != null and not arms.is_empty():
		k.append("arms")
	if arms_market != null and not arms_market.is_empty():
		k.append("arms_market")
	if not works_ask.is_empty():
		k.append("works_ask")
	if not rock.is_empty():
		k.append("rock")
	if not ways.is_empty():
		k.append("ways")
	if walls.n > 0 or walls.nav_version != 0 or walls.broken != 0:   # lane net-slices: as to_dict()
		k.append("walls")
	k.sort()
	return k

## MP-CORE: the canonical text (sorted keys, as `canonical()`) of `to_dict()[key]` alone, built from that key's state
## only. `buildings` / `agents`: only the rows with id in [lo, hi) (hi -1 = no upper bound), in their saved order;
## lo/hi are ignored for every other key. A key `to_dict()` would not write gives "null".
func canonical_part(key: String, lo := 0, hi := -1) -> String:
	var v = null
	match key:
		"stock":
			v = stock
		"stock_reserved":
			v = stock_reserved
		"storage_incoming":
			v = storage_incoming
		"buildings":
			v = _id_rows(buildings, lo, hi)
		"agents":
			v = _id_rows(agents, lo, hi)
		"next_id":
			v = next_id
		"home":
			v = [home.x, home.y]
		"regrow":
			var rg: Array = []
			for k in regrow:
				rg.append([k, regrow[k][0], regrow[k][1], regrow[k][2]])
			v = rg
		"reserved":
			var rs: Array = []
			for k in reserved:
				rs.append([k, reserved[k]])
			v = rs
		"eat_timer":
			v = eat_timer
		"hunger":
			v = hunger
		"produced":
			v = produced
		"growth":
			v = growth
		"relief":
			if relief > 0:
				v = relief
		"meal_credit":
			v = meal_credit
		"tech":
			v = tech.to_dict()
		"roads":
			v = _sorted_keys(roads)
		"mined":
			v = _pairs(mined)
		"auto_assign":
			v = auto_assign
		"sandbox":
			if sandbox:
				v = {"instant": instant_build}
		"econ":
			if econ != null and econ.chartered():
				v = econ.to_dict() if hi < 0 else econ.piece(lo)
		"mil":
			if mil != null and not mil.is_empty():
				v = mil.to_dict()
		"arms":
			if arms != null and not arms.is_empty():
				v = arms.to_save()
		"arms_market":
			if arms_market != null and not arms_market.is_empty():
				v = arms_market.to_save()
		"works_ask":
			if not works_ask.is_empty():
				v = works_ask
		"rock":
			if not rock.is_empty():
				v = rock
		"ways":
			if not ways.is_empty():
				v = ways
		"walls":
			if walls.n > 0 or walls.nav_version != 0 or walls.broken != 0:
				v = walls.to_dict()
	return JSON.stringify(v, "", true)

## The rows of `rows` (buildings or agents) whose id is in [lo, hi) (hi < 0: no upper bound), in their order.
static func _id_rows(rows: Array, lo: int, hi: int) -> Array:
	if lo <= 0 and hi < 0:
		return rows
	var out: Array = []
	for r in rows:
		var id := int(r.id)
		if id >= lo and (hi < 0 or id < hi):
			out.append(r)
	return out
