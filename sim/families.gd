extends RefCounted
## Lane families (DESIGN "Families, aging, migrants"): ages, children, old age and migrants.
##
## People stay unnamed. Every colonist (an agent Dictionary in colony.agents) carries two fields:
##   "born": the sim tick they were born (negative for people who arrived as adults), so their age is
##           derived, never ticked: age_days(a, tick) = (tick - born) / Defs.DAY_TICKS;
##   "ls":   the life stage: ADULT 0 (works), CHILD 1 (no job, eats less, plays near home), ELDER 2
##           (works and walks slower, no more children, dies of old age). Missing = ADULT (older saves).
## The stage is refreshed by the daily life pass, which visits each person once per game day, spread
## over the day (an accumulator: about one person every DAY_TICKS / population ticks, never a loop over
## everyone per tick). That pass also rolls old-age deaths and conceptions. Every roll is our own
## integer hash of (seed, cause salt, person id, tick): deterministic, and it never draws from the sim's
## shared RNG, so the rest of the sim replays exactly as before whenever nobody is born or dies.
## Nobody grows older while the town's player is away (Sim.away: offline and past the grace): step(c, true) moves "born"
## and the due births along with the clock instead. Everybody of the town is moved a whole day at once, in advance, and what
## is left of that day (rest_left, saved while there is any) is taken back when the player is here again: an absence counts
## to the second for each of them, wherever he is, and nobody ever looks older than he is.
##
## Births are cause-driven: a couple (two adults sharing a home: colonist "sh" = a housing building)
## conceives only with a free bed in the colony (expected babies count), no hunger and stored meals >=
## BIRTH_MEALS_PER_HEAD per head; the chance scales with wellbeing (food surplus, the parent's health and
## warmth). The child is born PREGNANCY_DAYS later at that home and sleeps there if it has room (else the
## night call finds it the nearest free bed, like anyone). Births stop by themselves when food per head falls or beds
## run out, so there is no starvation spiral.
##
## Immigration CONTRACT (lane civs2 calls it; keep it exactly):
##   pull_score() -> int 0..100 (free beds, food per head, jobs, recent deaths/raids; cached per day; quartered while
##       anyone is hungry, 0 while the policy is closed; lane civlife)
##   policy: "open" / "limited" / "closed" (Command {"type": "set_immigration_policy", "policy": ...}; saved; default "open")
##   accept_migrants({"from": civ_id, "adults": n, "children": n, "elders": n[, "reason": String]}) -> int accepted
## Saved under the Sim's optional "families" key (no save version bump); older saves load with everyone
## an adult of a spread of ages (adopt()).

const Defs = preload("res://sim/defs.gd")
const Pathfind = preload("res://sim/pathfind.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-B2: open jobs at a building's level

# ==== LIFE CLOCK: read from sim/civs/life_constants.gd, the one source shared with lane civs2's civ_life ====
const LC = preload("res://sim/civs/life_constants.gd")
const YEAR_DAYS := LC.YEAR_DAYS              # one game year = 12 game days = 2 h at 1x
const ADULT_AGE_DAYS := LC.ADULT_AGE_DAYS    # children grow up into working adults at 2 game years
const ELDER_AGE_DAYS := LC.ELDER_AGE_DAYS    # elders from 7 game years: work and walk slower, no more children
const OLD_AGE_HAZARD := LC.OLD_AGE_HAZARD    # old-age death chance per day past ELDER_AGE_DAYS, in 1/10000 (linear ramp)
const MAX_AGE_DAYS := LC.MAX_AGE_DAYS        # nobody lives past 12 game years
# ==== end LIFE CLOCK ====

const ADULT := 0
const CHILD := 1
const ELDER := 2

# Arrivals (landing colonists, settlers, migrant adults): adults aged 24..70 days, skewed young (the sum of two
# uniform draws: mean 47), so a few founders grow old within the first game years and most later.
const ARRIVAL_AGE_MIN_DAYS := 24
const ARRIVAL_AGE_SPAN_DAYS := 46
const MIGRANT_ELDER_SPAN_DAYS := 18     # migrant elders arrive aged ELDER_AGE_DAYS .. +18 days
# Children and elders
const CHILD_MEAL_PCT := LC.CHILD_FOOD_PCT  # a child eats half an adult's meals (life clock)
const ELDER_WORK_PCT := LC.ELDER_WORK_PCT  # elders work at 70 % speed ... (life clock)
const ELDER_WALK_PCT := LC.ELDER_WALK_PCT  # ... and walk at 75 % (life clock)
const PLAY_RADIUS := 3                  # children play within 3 tiles of their home
# Births: chance per fertile adult per daily check (1/10000) at full wellbeing. Each partner rolls, so a
# couple conceives ~8 % of days: ~0.9 births per couple-year (12 days) when beds and food allow.
const BIRTH_CHANCE := 420
const PREGNANCY_DAYS := 1               # conception to birth: one game day (10 game min)
const BIRTH_MEALS_PER_HEAD := 10        # stored meals per head to conceive (= GROWTH_MEALS_PER_COLONIST)
const BIRTH_MEALS_FULL := 20            # ... and full wellbeing from this many (half chance at BIRTH_MEALS_PER_HEAD)
# Immigration
const POLICIES := ["open", "limited", "closed"]
const REASON_WORDS := {"famine": "fleeing famine", "crash": "fleeing an economic crash", "overcrowding": "fleeing overcrowding",
	"unrest": "fleeing unrest", "collapse": "after their home collapsed", "war": "fleeing war",
	"opportunity": "looking for land and work"}   # civs2's reasons; others: "fleeing <reason>"
const MIGRANT_OVERFLOW := 3             # open: up to 3 people beyond the beds sleep rough
const LIMITED_PER_DAY := 4              # limited: free beds only, at most 4 people a day
const MIGRANT_EDGE_TILES := 28          # migrants walk in from this far out, on the side of their civ
const RECENT_TICKS := Defs.DAY_TICKS * 2   # deaths (not old age) and raids scare migrants off for 2 days
# Pull score parts (sum 100)
const PULL_BEDS := 30                   # full at 6 free beds
const PULL_FOOD := 30                   # full at 20 stored meals per head (0 while anyone is hungry)
const PULL_JOBS := 25                   # full at 5 open job slots beyond the idle adults
const PULL_SAFETY := 15                 # -5 per recent death, -10 per recent raid
const PULL_HUNGRY_DIV := 4              # lane civlife: anyone hungry quarters the whole pull (as famine does a civ's)

const SALT_AGE := 0x51a7
const SALT_OLD := 0x0ad1
const SALT_BIRTH := 0xb127
const SALT_PLAY := 0x91a3
const SALT_EDGE := 0xed6e
const SALT_CLINIC := 0xc11c             # v0.2.1 jobs (J3a): the clinic's save roll
const DIRS8 := [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1),
	Vector2i(0, -1), Vector2i(1, -1)]

var seed := 0
var policy := "open"
var pregnant: Array = []          # [due tick, home building id, parent id], conception order
var year := 0                     # current game year (from tick 0)
var births_year := 0              # this year's births / deaths (any cause) / migrants accepted
var deaths_year := 0
var migrants_year := 0
var births_prev := 0              # last year's, for the panel
var deaths_prev := 0
var births_total := 0
var deaths_old_total := 0
var migrants_total := 0
var rest_left := 0                # ticks that every "born" of this town is ahead (0 while its player is here)
var _bad: Array = []              # ticks of recent deaths that were not old age (pull score)
var _raids: Array = []            # ticks of recent raids (note_raid; the army lane calls it)
var _acc := 0                     # daily life pass: accumulator (people x ticks)
var _cur := 0                     # daily life pass: next index in colony.agents
var _pull := 0                    # cached pull score
var _pull_day := -1               # day it was computed for
var _mig_day := -1                # limited policy: day and count accepted that day
var _mig_today := 0
var _colony: WeakRef = null     # the colony (weak: the colony holds us as colony.families)

# --- Wiring ---------------------------------------------------------------------------------

## The Sim wires it after the landing / a load: `families = Families.new().setup(self[, saved])`. `saved` is the
## optional "families" save key (null / missing in older saves). Sets colony.families.
func setup(sim, saved = null):
	seed = int(sim.seed)
	if sim.colony.has_method("salted_seed"):   # MP-WORLD (net/MP_CONTRACT.md 7): pid 0 keeps the world seed
		seed = int(sim.colony.salted_seed(seed))
	_colony = weakref(sim.colony)
	sim.colony.families = self
	adopt(sim.colony, int(sim.tick))
	if typeof(saved) == TYPE_DICTIONARY:
		_from_save(saved)
	else:
		_refresh_day(sim.colony, int(sim.tick))
	return self

## Everyone without an age (older saves) becomes an adult with a spread of ages.
func adopt(c, tick: int) -> void:
	for a in c.agents:
		if not a.has("born"):
			a.merge(arrival_fields(tick, int(a.id)), true)

## Fields for a person arriving as an adult (Colony._new_agent: landing, settlers, bench).
static func arrival_fields(tick: int, id: int) -> Dictionary:
	var half := ARRIVAL_AGE_SPAN_DAYS / 2 + 1
	var days := ARRIVAL_AGE_MIN_DAYS + _hash3(SALT_AGE, id, 0) % half + _hash3(SALT_AGE, id, 2) % half
	return {"born": tick - days * Defs.DAY_TICKS - _hash3(SALT_AGE, id, 1) % Defs.DAY_TICKS, "ls": ADULT}

# --- Queries (view, other lanes) ----------------------------------------------------------------

static func age_days(a: Dictionary, tick: int) -> int:
	return maxi(0, tick - int(a.get("born", tick))) / Defs.DAY_TICKS

## Chance (1/10000) of dying of old age on a day at this age: 0 before ELDER_AGE_DAYS, then a linear ramp
## of OLD_AGE_HAZARD per day past it, certain from MAX_AGE_DAYS.
static func old_age_hazard(days: int) -> int:
	if days >= MAX_AGE_DAYS:
		return 10000
	return maxi(0, OLD_AGE_HAZARD * (days - ELDER_AGE_DAYS))

static func stage_for(days: int) -> int:
	if days < ADULT_AGE_DAYS:
		return CHILD
	if days >= ELDER_AGE_DAYS:
		return ELDER
	return ADULT

## Can this person take a job, haul or build? (Children can't.) Colony's job-pick predicate.
static func can_work(a: Dictionary) -> bool:
	return int(a.get("ls", ADULT)) != CHILD

static func is_child(a: Dictionary) -> bool:
	return int(a.get("ls", ADULT)) == CHILD

static func is_elder(a: Dictionary) -> bool:
	return int(a.get("ls", ADULT)) == ELDER

## Population by life stage: {"children", "adults", "elders"}.
func bands(c) -> Dictionary:
	var out := {"children": 0, "adults": 0, "elders": 0}
	for a in c.agents:
		match int(a.get("ls", ADULT)):
			CHILD:
				out.children += 1
			ELDER:
				out.elders += 1
			_:
				out.adults += 1
	return out

## Meal weight of the colony in percent of one adult (children eat CHILD_MEAL_PCT). Colony._tick_food.
func eat_weight(c) -> int:
	var w := 0
	for a in c.agents:
		w += CHILD_MEAL_PCT if int(a.get("ls", ADULT)) == CHILD else 100
	return maxi(1, w)

func pending_births() -> int:
	return pregnant.size()

## CONTRACT: how much people elsewhere want to move here, 0..100 (computed once a game day, in the tick).
func pull_score() -> int:
	return _pull

## The pull score in words, for the panel ("People want to move here: high").
static func pull_words(score: int) -> String:
	if score >= 80:
		return "very high"
	if score >= 60:
		return "high"
	if score >= 40:
		return "moderate"
	if score >= 20:
		return "low"
	return "very low"

## Raids scare migrants off for RECENT_TICKS. Army H2: sim.gd calls it on the TARGET colony's families when a raid
## party arrives (players[info.pid].families.note_raid(tick)). Integer ticks, kept ascending (the day pass prunes
## from the front); saved under the optional "raids" key and in has_state() only once non-empty, so a raid-free
## colony saves and hashes as before and old saves load with none.
func note_raid(tick: int) -> void:
	var t := int(tick)
	if not _raids.is_empty() and t < int(_raids[_raids.size() - 1]):
		t = int(_raids[_raids.size() - 1])
	_raids.append(t)

# --- Sim hooks ---------------------------------------------------------------------------------

## Once a second (Sim.step, after the colony): day/year bookkeeping, due births, the daily life pass.
## `rest` = the town's player is away: nobody grows older, nobody is born. `out` = its people on the road (couriers).
func step(c, rest := false, out := []) -> void:
	var t: int = c.tick
	if t / Defs.DAY_TICKS != _pull_day:
		_refresh_day(c, t)
	if rest:
		for e in pregnant:
			e[0] = int(e[0]) + 30
		if rest_left <= 0:
			_shift(c, out, Defs.DAY_TICKS)
			rest_left = Defs.DAY_TICKS
		rest_left -= 30
	else:
		wake(c, out)
		if not pregnant.is_empty():
			_births_due(c)
	_acc += c.agents.size() * 30
	var guard := 0
	while _acc >= Defs.DAY_TICKS and guard < 16 and not c.agents.is_empty():
		_acc -= Defs.DAY_TICKS
		guard += 1
		_cur = _cur % c.agents.size()
		if rest:
			clinic_heal(c, c.agents[_cur])
			_cur += 1
		elif not _daily(c, c.agents[_cur]):
			_cur += 1
	if c.agents.is_empty():
		_acc = 0

## Colony._kill: count it; a death that is not old age scares migrants off for a while; a parent's
## pregnancy ends with them.
func on_death(c, a: Dictionary, cause: String) -> void:
	deaths_year += 1
	if cause == "old age":
		deaths_old_total += 1
	else:
		_bad.append(int(c.tick))
	for i in range(pregnant.size() - 1, -1, -1):
		if int(pregnant[i][2]) == int(a.id):
			pregnant.remove_at(i)

## Colony._think: a child with nothing to do plays near home (true = handled).
func think_child(c, a: Dictionary) -> bool:
	if int(a.get("ls", ADULT)) != CHILD:
		return false
	# Lane cit-perf: citizens on only, a play think shares the colony's idle searches a tick (HostColony.idle_capped).
	if c.cit_host != null and c.cit_host.idle_capped(c):
		return true
	var centre: Vector2i = c.home
	var hb = c.building(int(a.sh)) if int(a.get("sh", 0)) != 0 else null
	if hb != null:
		centre = c.center(hb)
	var h := _roll_raw(SALT_PLAY, int(a.id), int(c.tick))
	var span := PLAY_RADIUS * 2 + 1
	var p := Vector2i(posmod(centre.x + h % span - PLAY_RADIUS, Defs.WORLD_W), centre.y + (h / 64) % span - PLAY_RADIUS)
	# Skip spots walled off from the crate (memoised flood, cleared when buildings change): a failed A* costs a
	# full MAX_EXPAND search, and children re-pick a spot every few seconds.
	if c.world.passable(p.x, p.y) and not c._enclosed(p.x, p.y, Vector2i.ONE):
		a.task = {"k": "wander", "s": "go", "t": Defs.tkey(p.x, p.y)}
	else:
		a.wait = 20
	return true

## Command {"type": "set_immigration_policy", "policy": "open" | "limited" | "closed"}.
func apply_policy(sim, cmd: Dictionary) -> void:
	var p := String(cmd.get("policy", ""))
	if not POLICIES.has(p):
		sim.event("Can't set the immigration policy: \"%s\" is not open, limited or closed." % p, _pid())
		return
	if p != policy:
		policy = p
		var c = _colony.get_ref() if _colony != null else null
		if c != null:
			_pull = _compute_pull(c)      # lane civlife: the new policy counts from now, not from tomorrow
		sim.event("Immigration policy: %s." % p, _pid())

## MP-WORLD: the pid of the colony we belong to (its messages go to that player), -1 = unknown (everyone).
func _pid() -> int:
	var c = _colony.get_ref() if _colony != null else null
	var p = c.get("pid") if c != null else null
	return int(p) if p != null else -1

## CONTRACT: a group of migrants asks to move in. Returns how many were accepted: open = up to the free
## beds + MIGRANT_OVERFLOW sleeping rough (overall), limited = free beds only and at most LIMITED_PER_DAY a
## day, closed = 0. Adults are taken first, then children, then elders. The accepted walk in as a group
## from the side of their civ (or a colony edge) and a toast says who came and why.
func accept_migrants(group: Dictionary) -> int:
	var c = _colony.get_ref() if _colony != null else null
	if policy == "closed" or c == null:
		return 0
	var na := maxi(0, int(group.get("adults", 0)))
	var nc := maxi(0, int(group.get("children", 0)))
	var ne := maxi(0, int(group.get("elders", 0)))
	if na + nc + ne <= 0:
		return 0
	var pop: int = c.population()
	var free := maxi(0, int(c.housing_capacity()) - pop)
	var room := 0
	var day := int(c.tick) / Defs.DAY_TICKS
	if policy == "limited":
		if day != _mig_day:
			_mig_day = day
			_mig_today = 0
		room = mini(free, LIMITED_PER_DAY - _mig_today)
	else:
		room = maxi(0, int(c.housing_capacity()) + MIGRANT_OVERFLOW - pop)
	room = mini(room, Defs.POP_MAX - pop)
	if c.cit != null and (int(c.cit.idle_mode) & 256) != 0:
		# Lane cit-idle4 (bit 256): in a citizens town nobody sleeps rough on arrival: only as many as there are beds
		# a newcomer could sleep in (public beds nobody needs), the rest of the group is turned away.
		room = mini(room, int(c.cit_host.newcomer_beds()))
	if room <= 0:
		return 0
	na = mini(na, room)
	nc = mini(nc, room - na)
	ne = mini(ne, room - na - nc)
	var n := na + nc + ne
	if policy == "limited":
		_mig_today += n
	var from := int(group.get("from", -1))
	# v0.2.3 transport (sim/transport/API.md 5): a colony with a harbour gets the group by ship (Transport.migrant_ship
	# queues an arrival; ARRIVE_TICKS later Colony.ship_migrants lands them at the harbour). No harbour, or no ports at
	# all (sim.transport null), and they walk in as before (same state, same hashes).
	if n > 0 and _by_ship(c, n, nc, ne):
		migrants_year += n
		migrants_total += n
		c._event(_ship_msg(group, n, from, c))
		return n
	var spot := _edge_spot(c, from)
	var goal := _home_spot(c)
	var t: int = c.tick
	var placed := 0
	for off: Vector2i in c._rings(6):
		if placed >= n:
			break
		var p := Vector2i(posmod(spot.x + off.x, Defs.WORLD_W), spot.y + off.y)
		if not c.world.passable(p.x, p.y):
			continue
		var a: Dictionary = c._new_agent(p)
		migrant_age(a, 0 if placed < na else (CHILD if placed < na + nc else ELDER), t)
		a.task = {"k": "wander", "s": "go", "t": Defs.tkey(goal.x, goal.y)}
		c.agents.append(a)
		if c.cit_host != null:   # citizens (lane cit1): the group is one new household (its first member founds it)
			c.cit_host.added(a, 0 if placed == 0 else int(c.agents[c.agents.size() - 1 - placed].id), true)
		placed += 1
	migrants_year += placed
	migrants_total += placed
	if c.has_method("note_away"): c.note_away("came", placed)
	if placed > 0:
		var who := "1 person" if placed == 1 else "%d people" % placed
		var civ_name := ""
		if c.civs != null and from >= 0:
			civ_name = String(c.civs.civ_name(from))
		var msg := "%s arrived from %s" % [who, civ_name if civ_name != "" else "the wilds"]
		var reason := String(group.get("reason", "")).strip_edges()
		if reason != "":
			msg += ", " + String(REASON_WORDS.get(reason, reason if reason.begins_with("fleeing") else "fleeing " + reason))
		c._event(msg + ".")
	return placed

# --- Internals ---------------------------------------------------------------------------------

## v0.2.3 transport: true when the colony's sim has ports and a harbour took the group (Transport.migrant_ship).
## v023-simfix: the group's children and elders ride along (nc, ne) and land as children and elders (Colony.ship_migrants).
func _by_ship(c, n: int, nc: int, ne: int) -> bool:
	var ph = c.get("port_host")
	if ph == null:
		return false
	var tr = ph.get("transport")
	var pid := _pid()
	if tr == null or pid < 0:
		return false
	return bool(tr.migrant_ship(ph, pid, n, nc, ne))

## A newcomer's age (agent `a` just made by Colony._new_agent at tick t, an adult): stage 0 = stays an adult,
## CHILD = a child under ADULT_AGE_DAYS, ELDER = ELDER_AGE_DAYS .. + MIGRANT_ELDER_SPAN_DAYS. Rolled from the agent id
## and t, so the walking group (accept_migrants) and the ship group (Colony.ship_migrants) age people the same way.
func migrant_age(a: Dictionary, stage: int, t: int) -> void:
	if stage != CHILD and stage != ELDER:
		return                                # arrival_fields already made an adult
	var h := _roll_raw(SALT_AGE, int(a.id), t)
	if stage == CHILD:
		a.born = t + rest_left - (h % ADULT_AGE_DAYS) * Defs.DAY_TICKS - (h / 32) % Defs.DAY_TICKS
		a.ls = CHILD
	else:
		a.born = t + rest_left - (ELDER_AGE_DAYS + h % (MIGRANT_ELDER_SPAN_DAYS + 1)) * Defs.DAY_TICKS - (h / 32) % Defs.DAY_TICKS
		a.ls = ELDER

## "3 people from Eldoria are coming by ship, fleeing war." (the landing itself says "3 people arrived by ship.").
func _ship_msg(group: Dictionary, n: int, from: int, c) -> String:
	var who := "1 person" if n == 1 else "%d people" % n
	var civ_name := ""
	if c.civs != null and from >= 0:
		civ_name = String(c.civs.civ_name(from))
	var msg := "%s from %s %s coming by ship" % [who, civ_name if civ_name != "" else "the wilds", "is" if n == 1 else "are"]
	var reason := String(group.get("reason", "")).strip_edges()
	if reason != "":
		msg += ", " + String(REASON_WORDS.get(reason, reason if reason.begins_with("fleeing") else "fleeing " + reason))
	return msg + "."

## The player is here again: what was counted in advance and is not over yet counts after all.
func wake(c, out := []) -> void:
	if rest_left > 0:
		_shift(c, out, -rest_left)
		rest_left = 0

## Everybody of the town: at home, soldiers and crews (not in c.agents), couriers.
static func _shift(c, out: Array, n: int) -> void:
	for who: Array in [c.agents, c.mil.people() if c.mil != null else [], out]:
		for a in who:
			a.born = int(a.get("born", c.tick)) + n

## The daily check for one person: life stage, old age, conception. True if they died (removed).
func _daily(c, a: Dictionary) -> bool:
	var t: int = c.tick
	clinic_heal(c, a)
	var days := age_days(a, t)
	var ls := stage_for(days)
	var was := int(a.get("ls", ADULT))
	if ls != was:
		a.ls = ls
		if was == CHILD and ls != CHILD:
			c._event("A child has grown up and can work now.")
	if ls == ELDER:
		if _roll(SALT_OLD, int(a.id), t) < old_age_hazard(days):
			c._kill(a, "old age")
			return true
		return false
	if ls == ADULT:
		_try_conceive(c, a)
	return false

## v0.2.1 jobs (lane v021-J3a, jobs-plan 7.1): a staffed clinic heals the hurt faster, at the daily pass. Only with
## the citizens' jobs on (c.cit.schools exists); otherwise nothing changes (jobs-off games stay byte-identical).
func clinic_heal(c, a: Dictionary) -> void:
	var cz = c.get("cit")
	if cz == null or not cz.jobs_on or cz.schools == null:
		return
	var h: int = cz.schools.clinic_heal_hp()
	if h > 0 and int(a.hp) > 0 and int(a.hp) < Defs.COLONIST_HP:
		a.hp = mini(Defs.COLONIST_HP, int(a.hp) + h)

## v0.2.1 jobs (J3a): a staffed clinic turns clinic_save_pct % of deaths that are not old age into "down" (hp 1); a
## doctor doubles it. Colony.hurt asks this before a HARD kill (J2 hook). True = saved (the caller does not kill).
func clinic_save(c, a: Dictionary, cause: String) -> bool:
	if cause == "old age":
		return false
	var cz = c.get("cit")
	if cz == null or not cz.jobs_on or cz.schools == null:
		return false
	var p: int = cz.schools.clinic_save_pct()
	if p <= 0 or _roll(SALT_CLINIC, int(a.id), int(c.tick)) >= p * 100:
		return false
	a.hp = 1
	a.down = true
	return true

func _try_conceive(c, a: Dictionary) -> void:
	var hid := int(a.get("sh", 0))
	if hid == 0 or a.down:
		return
	var pop: int = c.population()
	var pend := 0
	for p in pregnant:
		if int(p[1]) == hid:
			pend += 1
	var meals: int = c.food_meals()
	if birth_stop(c, hid, pend, -1, _town_stop(c, pop, meals)) != "":
		return
	var fertile := 0
	for o in c.agents:
		if int(o.get("sh", 0)) == hid and int(o.get("ls", ADULT)) == ADULT and not o.down:
			fertile += 1
	if fertile / 2 <= pend:
		return                                    # every couple in this home is already expecting
	# Wellbeing 0..100: food surplus (50 at BIRTH_MEALS_PER_HEAD, 100 at BIRTH_MEALS_FULL per head), halved
	# when the parent is hurt (under half health) or cold.
	var per := meals / maxi(1, pop)
	var wb := 50 + 50 * mini(per - BIRTH_MEALS_PER_HEAD, BIRTH_MEALS_FULL - BIRTH_MEALS_PER_HEAD) / (BIRTH_MEALS_FULL - BIRTH_MEALS_PER_HEAD)
	if int(a.hp) * 2 < Defs.COLONIST_HP or int(a.cold) > 0:
		wb /= 2
	if _roll(SALT_BIRTH, int(a.id), int(c.tick)) >= BIRTH_CHANCE * wb / 100:
		return
	pregnant.append([int(c.tick) + PREGNANCY_DAYS * Defs.DAY_TICKS, hid, int(a.id)])

## Person aid lives in home hid now (0 = none), and so will the baby.
func moved(aid: int, hid: int) -> void:
	for p in pregnant:
		if int(p[2]) == aid:
			p[1] = hid

## What the whole town says to a new baby: ["" / "max" (POP_MAX people) / "room" (no free bed; expected babies count),
## too little food per head?].
func _town_stop(c, pop: int, meals: int) -> Array:
	var n: int = pop + pregnant.size()
	var full := "max" if at_cap(pop) else ("room" if n >= int(c.housing_capacity()) else "")
	return [full, meals < n * BIRTH_MEALS_PER_HEAD]

## The most people a town can have, and every baby on the way will be one of them.
func at_cap(pop: int) -> bool:
	return pop + pregnant.size() >= Defs.POP_MAX

## Why no child can come in home `hid`: "" = one can, "home" = no finished home, "food", "room" = no free bed in the whole
## town, "full" = none in this home, "max" = POP_MAX. The births ask this, and so does the Families card (couples_stopped):
## one rule. pend = babies on the way there, used = people who sleep there (-1 = ask the colony), town = _town_stop.
func birth_stop(c, hid: int, pend: int, used: int, town: Array) -> String:
	if town[0] == "max":
		return "max"                              # first: no food and no house helps against it
	if c.hunger != 0:
		return "food"
	var home = c.building(hid) if hid > 0 else null
	if home == null or not home.done or int(Levels.row(home).get("beds", 0)) == 0:
		return "home"
	if town[0] != "":
		return town[0]
	if c.cit_host != null and (used if used >= 0 else int(c._slots_used(hid))) + pend >= int(Levels.row(home).get("beds", 0)):
		return "full"                             # citizens (lane cit1): a free bed in the family's own home
	return "food" if town[1] else ""

const STOPS := ["home", "room", "full", "max", "food"]    # the order they are named in when as many couples wait for each

## Lane births (the Families card): the couples who can't have a child now, by reason: {"home": n, "room": n, ...}. A
## couple is what the births count: two grown-ups under 84 in one home (with no home: in one family), nobody expecting.
## Read only, one walk over the people and one over the homes; the card asks once a day.
func couples_stopped(c) -> Dictionary:
	var used := {}                                # home -> people who sleep there
	var able := {}                                # home (or minus the family, with no home) -> grown-ups
	for a in c.agents:
		var hid := int(a.get("sh", 0))
		if hid != 0:
			used[hid] = int(used.get(hid, 0)) + 1
		elif int(a.get("hh", 0)) > 0:
			hid = -int(a.hh)
		if hid != 0 and int(a.get("ls", ADULT)) == ADULT and not a.down:
			able[hid] = int(able.get(hid, 0)) + 1
	var pend := {}
	for p in pregnant:
		pend[int(p[1])] = int(pend.get(int(p[1]), 0)) + 1
	var town: Array = _town_stop(c, c.population(), c.food_meals())
	var out := {}
	for hid in able:
		var p: int = int(pend.get(hid, 0))
		var n: int = int(able[hid]) / 2 - p
		if n <= 0:
			continue
		var why := birth_stop(c, hid, p, int(used.get(hid, 0)), town)
		if why != "":
			out[why] = int(out.get(why, 0)) + n
	return out

func _births_due(c) -> void:
	var i := 0
	while i < pregnant.size():
		var p: Array = pregnant[i]
		if int(c.tick) < int(p[0]):
			i += 1
			continue
		pregnant.remove_at(i)
		_birth(c, p)

func _birth(c, p: Array) -> void:
	var parent = c.agent(int(p[2]))
	if parent == null or c.population() >= Defs.POP_MAX:
		return
	var home = c.building(int(p[1]))
	var centre: Vector2i = c.center(home) if home != null else c._agent_tile(parent)
	var spot := Vector2i(-1, -1)
	for off: Vector2i in c._rings(4):
		var q := Vector2i(posmod(centre.x + off.x, Defs.WORLD_W), centre.y + off.y)
		if c.world.passable(q.x, q.y):
			spot = q
			break
	if spot.x < 0:
		spot = c._agent_tile(parent)
	var kid: Dictionary = c._new_agent(spot)
	kid.born = int(c.tick) + rest_left      # (SPACE: born while the planet slept, before its first tick awake)
	kid.ls = CHILD
	var room: bool = home != null and c._slots_used(home.id) < int(Levels.row(home).get("beds", 0))
	if room:
		c.move_bed(kid, int(home.id))   # lane kept-fix: a second baby this tick sees this bed taken
	c.agents.append(kid)
	if c.cit_host != null:
		c.cit_host.added(kid, int(parent.id))   # citizens (lane cit1): the baby joins the parent's household
	births_year += 1
	births_total += 1
	if c.has_method("note_away"): c.note_away("born")
	c._event("A child was born. Population %d." % c.population())

## Start of a game day: roll the year counters, forget old scares, recompute the pull score.
func _refresh_day(c, t: int) -> void:
	_pull_day = t / Defs.DAY_TICKS
	var y := _pull_day / YEAR_DAYS
	if y != year:
		births_prev = births_year if y == year + 1 else 0
		deaths_prev = deaths_year if y == year + 1 else 0
		births_year = 0
		deaths_year = 0
		migrants_year = 0
		year = y
	for arr in [_bad, _raids]:
		while not arr.is_empty() and t - int(arr[0]) > RECENT_TICKS:
			arr.pop_front()
	_pull = _compute_pull(c)

func _compute_pull(c) -> int:
	var pop: int = c.population()
	var free_beds: int = maxi(0, int(c.housing_capacity()) - pop)
	# Lane cit-idle4 (idle_mode bit 256; round 3, default s11 Hard: 17 of 18 deaths were newcomer households with no
	# home, asleep outside, while capacity - pop said beds were free: they were family beds, and a family home sleeps
	# only its own family): count only the beds a newcomer could sleep in tonight, and gate every part by them (below).
	var gate: bool = c.cit != null and (int(c.cit.idle_mode) & 256) != 0
	if gate:
		free_beds = int(c.cit_host.newcomer_beds())
	var beds := mini(PULL_BEDS, free_beds * PULL_BEDS / 6)
	var food := 0
	if c.hunger == 0:
		food = mini(PULL_FOOD, int(c.food_meals()) * PULL_FOOD / (maxi(1, pop) * 20))
	var open := 0
	for b in c.buildings:
		if b.done:
			open += maxi(0, int(Levels.row(b).get("cap", 0)) - int(b.workers))
	var jobs := mini(PULL_JOBS, maxi(0, open - int(c.idle_count())) * PULL_JOBS / 5)
	if c.cit != null and (int(c.cit.idle_mode) & 32) != 0:
		# Lane cit-idle2 (round 2, s11 Hard: open jobs drew 44 settlers vs 16, and homeless groups of 3 died outside):
		# a job draws a newcomer only as far as a bed waits (full at 6 free beds, as the beds part)
		# round 2c (s11 player: homeless groups kept coming to a full town for its public food): the food part too
		var bed_k: int = mini(6, free_beds)
		jobs = jobs * bed_k / 6
		food = food * bed_k / 6
	var safety := maxi(0, PULL_SAFETY - 5 * _bad.size() - 10 * _raids.size())
	if gate:
		safety = safety * mini(6, free_beds) / 6   # cit-idle4: a safe town with no bed draws nobody either
	var p := beds + food + jobs + safety
	if c.hunger > 0:
		p /= PULL_HUNGRY_DIV          # lane civlife: a hungry colony draws almost nobody (was: only its food part 0)
	if policy == "closed":
		p = 0                         # lane civlife: closed = not a destination at all (no group walks here to be refused)
	return clampi(p, 0, 100)

## Where migrants appear: MIGRANT_EDGE_TILES out towards their civ (else a seeded direction), on a tile
## with a walkable way to the crate (one bounded A* per try); closer in if the far edge is cut off.
func _edge_spot(c, from: int) -> Vector2i:
	var dir := Vector2i.ZERO
	if c.civs != null and c.civs.civs.has(from):
		var tr: Array = c.civs.civs[from].territory
		dir = Vector2i(Defs.wrap_dx(int(tr[0]), c.home.x), int(tr[1]) - c.home.y)
	if dir == Vector2i.ZERO:
		dir = DIRS8[_roll_raw(SALT_EDGE, from, int(c.tick) / Defs.DAY_TICKS) % 8]
	var m := maxi(absi(dir.x), absi(dir.y))
	var goals := {}
	for off: Vector2i in c._rings(2):
		var g := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.world.passable(g.x, g.y):
			goals[Defs.tkey(g.x, g.y)] = true
	for dist in [MIGRANT_EDGE_TILES, 20, 12]:
		var aim := Vector2i(posmod(c.home.x + dir.x * dist / m, Defs.WORLD_W),
			clampi(c.home.y + dir.y * dist / m, 2, Defs.WORLD_H - 3))
		for off: Vector2i in c._rings(3):
			var p := Vector2i(posmod(aim.x + off.x, Defs.WORLD_W), aim.y + off.y)
			if c.world.passable(p.x, p.y):
				if goals.is_empty() or Pathfind.find(c.world, p, goals, c.home) != null:
					return p
				break                              # one search per distance
	return _home_spot(c)

## A free tile next to the crate (where migrants head, and the fallback arrival point).
func _home_spot(c) -> Vector2i:
	for off: Vector2i in c._rings(4):
		if off == Vector2i.ZERO:
			continue
		var p := Vector2i(posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y)
		if c.world.passable(p.x, p.y):
			return p
	return c.home

## 0..9999 for a cause (salt), a person and a tick: our own hash, seeded by the world.
func _roll(salt: int, id: int, tick: int) -> int:
	return _roll_raw(salt, id, tick) % 10000

func _roll_raw(salt: int, id: int, tick: int) -> int:
	return _hash3((seed & 0x7fffffff) ^ salt, id, tick)

## Hand-rolled integer hash (not Godot's hash(): stable across engine versions), 31 bits.
static func _hash3(a: int, b: int, c: int) -> int:
	var h := ((a & 0x7fffffff) * 374761393 + (b & 0x7fffffff) * 668265263 + (c & 0xffffffff) * 1103515245) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return (h ^ (h >> 15)) & 0x7fffffff

# --- Save ------------------------------------------------------------------------------------

func to_save() -> Dictionary:
	var d := {"policy": policy, "pregnant": pregnant.duplicate(true), "year": year,
		"births_year": births_year, "deaths_year": deaths_year, "migrants_year": migrants_year,
		"births_prev": births_prev, "deaths_prev": deaths_prev, "births_total": births_total,
		"deaths_old_total": deaths_old_total, "migrants_total": migrants_total,
		"bad": _bad.duplicate(), "raids": _raids.duplicate(), "acc": _acc, "cur": _cur,
		"pull": _pull, "pull_day": _pull_day, "mig_day": _mig_day, "mig_today": _mig_today}
	if rest_left > 0:
		d["rest_left"] = rest_left
	return d

func _from_save(d: Dictionary) -> void:
	policy = String(d.get("policy", "open"))
	if not POLICIES.has(policy):
		policy = "open"
	pregnant.clear()
	for p in d.get("pregnant", []):
		if typeof(p) == TYPE_ARRAY and p.size() >= 3:
			pregnant.append([int(p[0]), int(p[1]), int(p[2])])
	year = int(d.get("year", 0))
	births_year = int(d.get("births_year", 0))
	deaths_year = int(d.get("deaths_year", 0))
	migrants_year = int(d.get("migrants_year", 0))
	births_prev = int(d.get("births_prev", 0))
	deaths_prev = int(d.get("deaths_prev", 0))
	births_total = int(d.get("births_total", 0))
	deaths_old_total = int(d.get("deaths_old_total", 0))
	migrants_total = int(d.get("migrants_total", 0))
	_bad.clear()
	for v in d.get("bad", []):
		_bad.append(int(v))
	_raids.clear()
	for v in d.get("raids", []):
		_raids.append(int(v))
	_acc = int(d.get("acc", 0))
	_cur = int(d.get("cur", 0))
	_pull = int(d.get("pull", 0))
	_pull_day = int(d.get("pull_day", -1))
	_mig_day = int(d.get("mig_day", -1))
	_mig_today = int(d.get("mig_today", 0))
	rest_left = clampi(int(d.get("rest_left", 0)), 0, Defs.DAY_TICKS)

## True once anything has happened (a day ticked, a birth due, a count, a policy change). Sim.state_array adds
## canonical() only then, so a colony-less run (and its hash) is unchanged from before families. The caches
## (_pull, _pull_day) are derived at setup, so they don't count on their own.
func has_state() -> bool:
	return policy != "open" or not pregnant.is_empty() or year != 0 or births_year != 0 or deaths_year != 0 \
		or migrants_year != 0 or births_prev != 0 or deaths_prev != 0 or births_total != 0 or deaths_old_total != 0 \
		or migrants_total != 0 or not _bad.is_empty() or not _raids.is_empty() or _acc != 0 or _cur != 0 \
		or _mig_day != -1 or _mig_today != 0 or rest_left > 0

## Canonical text (sorted keys) for determinism checks.
func canonical() -> String:
	return JSON.stringify(to_save(), "", true)
