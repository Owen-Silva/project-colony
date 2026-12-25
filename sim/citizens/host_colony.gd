extends RefCounted
## Citizens phase 1 (CIT-HOOK, lane cit1): the host interface of CITIZENS_CONTRACT section 3 on the real colony, plus
## the colony-side citizen rules that the small hooks in sim/colony.gd, hauling.gd, orders.gd, automation.gd and
## families.gd call. It exists only while citizens are on (Sim.citizens_new_worlds at new_game, or a save holding the
## "citizens" key): with the flag off, colony.cit and colony.cit_host stay null and every hook is one skipped null test.
## Contract rule 5: no preload of sim/colony.gd or sim/sim.gd; `c` (Colony) and `sim` (Sim) are duck-typed.
## Integer only; no RNG (the commons search is the colony's own deterministic _find_gather).

const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Citizens = preload("res://sim/citizens/citizens.gd")
const Families = preload("res://sim/families.gd")
const Automation = preload("res://sim/automation.gd")
const Weather = preload("res://sim/weather.gd")   # lane sun-l3: this colony's storm (works_late)
const DE = preload("res://sim/econ/defs_econ.gd")
const Levels = preload("res://sim/levels.gd")   # v0.2.4 LV-B2: a public building's workers at its level
const LevelsGrowth = preload("res://sim/levels_growth.gd")   # v0.2.4 LV-CIT: desirability for the upgrade trigger
const Look = preload("res://sim/look.gd")   # lane look-pure: a step and a panel keep separate per-tick answers
const Pad = preload("res://sim/space/pad.gd")   # lane space-test: what a rocket being built still takes
const ECON_SCALE := 5            # = Colony.ECON_SCALE (contract rule 5: colony.gd is not preloaded here)

## Commons (hand gathering, no building): the good -> the building kind whose tiles and radius rules it borrows.
const COMMONS_KIND := {Defs.Res.FOOD: "forager", Defs.Res.LOGS: "woodcutter", Defs.Res.STONE: "quarry"}
const COMMONS_RADIUS := 14        # tiles round the family's home (the crate before they have one)
const COMMONS_SKIP_MAX := 64
## Lane cit-idle: how long a family's hand gathering of a good stays "dry" (worth 0 to the work pass) after a think
## found no room for it in storage / no tile of it in reach. Then they try it again (storage empties, plants regrow).
const COMMONS_FULL_TICKS := 3600  # one review period (2 game minutes)
const COMMONS_DRY_TICKS := 9000   # half a day
## Round 2c: berries regrow every Defs.BUSH_REGROW_TICKS, so a no-bush-in-reach food mark lasts half of that (a
## 9000-tick mark skipped two regrow cycles: s1 families sat idle beside regrown bushes while the public food ran out).
const COMMONS_FOOD_DRY_TICKS := Defs.BUSH_REGROW_TICKS / 2
const COMMONS_ID := 1 << 40       # stand-in building ids for _find_gather's candidate cache (never a real id)
## Lane cit-idle3 (idle_mode bit 128): a family with no berries within COMMONS_RADIUS of home looks this far before the
## food is marked dry (Colony._rings covers at most 20). Its stand-ins take ids from COMMONS_FAR_ID (never a real id).
const COMMONS_FAR_RADIUS := 20
const COMMONS_FAR_ID := (1 << 40) + (1 << 36)
## Lane cit-idle4 (idle_mode bit 2048): the order a free crew member tries the goods by hand after the one the crew
## needs (_crew_gather) has no tile in reach or no room.
const CREW_HAND_ORDER := [Defs.Res.LOGS, Defs.Res.STONE, Defs.Res.FOOD]
const AGENT_FIELDS := {"hh": 0, "gov": 0, "job": 0, "jt": 0, "co": 0, "cl": 0, "hun": 0, "mc": 0, "eh": 0}

# No reference cycles (a RefCounted cycle would keep a whole old world alive after New Game or Load): the colony owns
# the facade and this host, the facade holds this host, and this host sees the sim, the colony and the facade
# through weak references only.
var _wsim: WeakRef = null
var _wc: WeakRef = null
var sim:
	get:
		return _wsim.get_ref() if _wsim != null else null
var c:
	get:
		return _wc.get_ref() if _wc != null else null
var cit:
	get:
		var col = c
		return col.cit if col != null else null
var landed := false               # the landing party arrives on the first step (the difficulty command is in by then)
var crate_store := 0              # the party's crate room (DefsCit.party: 250 + 12 per head)
var eat_id := 0                   # the colonist fed last: meals go round in ascending id
var _commons_skip := []           # [tile, retry tick] shared by both search radii
var posts := {}                   # lane cit-bal: public building id -> jobs a crew member left by leaving the crew;
                                  # the next free crew member takes it back (the player's +/- staffing stays as set)
var held := {}                    # lane cit-crew2: public building id -> the workers Owen set with + / - (cit_staff);
                                  # a public building without an entry is staffed to its cap by the free crew (auto)
var pins := {}                    # lane crew-work: crew member id -> the public building Owen put them at (cit_post);
                                  # set_workers' "-", the auto fill and the busiest-gives-one-back never move them

## Lane cit-crew2: free crew staff open public jobs on their own every STAFF_TICKS (the old game's auto-assign, which
## citizens worlds have on from the start). Owen's + / - (cit_staff) sets a building's count and the auto fill keeps to
## it. While a public site is open, half the crew stays free (staff_keep) to supply and build it.
const STAFF_TICKS := 150
## Lane cit-food: the public jobs that put meals in the public stock (berries, crops, mutton), filled first while the
## public food is under FOOD_DAYS days of the crew's pay (food_low).
const FOOD_KINDS := {"forager": true, "farm": true, "ranch": true}
const FOOD_DAYS := 2
## Lane cit-idle3 (idle_mode bit 64): a public food job "pays for itself" when its building's good is eaten (a farm in a
## wheat world makes wheat, a ranch wool: not) and a worker's day there (DC.UNITS_DAY) is at least this many times the
## crew's daily pay (farm 15, forager 18 against the default pay 5).
const FOOD_PAYS_X := 2
const NO_CREW := "No free crew. Hire more in Government (G); the job fills when one is free."
var _commons := {}                # derived: hid * 8 + res -> stand-in building for Colony._find_gather (never saved)
var _commons_far := {}            # derived (lane cit-idle3, bit 128): the same at COMMONS_FAR_RADIUS (never saved)
## derived (lane gov-laws): the sim tick _lit was built for (never saved)
var _lit_tick2 := PackedInt64Array([-1, -1])
var _lit_tick: int:
	get: return _lit_tick2[Look.on]
	set(v): Look.put(_lit_tick2, v)
## derived: finished building id -> true within warmth of a finished campfire
var _lit2 := [{}, {}]
var _lit: Dictionary:
	get: return _lit2[Look.on]
	set(v): _lit2[Look.on] = v
## derived (lane cit-idle2): the sim tick _need was counted for (never saved)
var _need_tick2 := PackedInt64Array([-1, -1])
var _need_tick: int:
	get: return _need_tick2[Look.on]
	set(v): Look.put(_need_tick2, v)
## derived: own * RES_COUNT + res -> what that owner's open sites still need of it
var _need2 := [{}, {}]
var _need: Dictionary:
	get: return _need2[Look.on]
	set(v): _need2[Look.on] = v
## derived with _need: res -> the part of the public need that is level ups (panel-1222)
var _need_up2 := [{}, {}]
var _need_up: Dictionary:
	get: return _need_up2[Look.on]
	set(v): _need_up2[Look.on] = v
## derived with _need (lane store-fix): res -> what public sites and level ups nobody can walk to just now still need
var _need_far2 := [{}, {}]
var _need_far: Dictionary:
	get: return _need_far2[Look.on]
	set(v): _need_far2[Look.on] = v
## derived with _need (lane space-test): res -> the part of the public need that rockets being built still take
var _need_pad2 := [{}, {}]
var _need_pad: Dictionary:
	get: return _need_pad2[Look.on]
	set(v): _need_pad2[Look.on] = v
## derived (lane brick-first): the sim tick _mk_need was counted for; -1 whenever _need is counted anew (never saved)
var _mk_tick2 := PackedInt64Array([-1, -1])
var _mk_tick: int:
	get: return _mk_tick2[Look.on]
	set(v): Look.put(_mk_tick2, v)
## derived: res -> what the town's own kiln, cement works and glassworks still take of it for the goods public sites lack
var _mk_need2 := [{}, {}]
var _mk_need: Dictionary:
	get: return _mk_need2[Look.on]
	set(v): _mk_need2[Look.on] = v
## derived with _mk_need: res -> the kind it is left for (words only)
var _mk_kind2 := [{}, {}]
var _mk_kind: Dictionary:
	get: return _mk_kind2[Look.on]
	set(v): _mk_kind2[Look.on] = v
## derived (lane cit-idle2): the sim tick _short was judged for (never saved)
var _short_tick2 := PackedInt64Array([-1, -1])
var _short_tick: int:
	get: return _short_tick2[Look.on]
	set(v): Look.put(_short_tick2, v)
## derived: pub_food_short() at _short_tick
var _short2 := [false, false]
var _short: bool:
	get: return _short2[Look.on]
	set(v): _short2[Look.on] = v
## derived (lane cit-idle4): the sim tick _bank was judged for (never saved)
var _bank_tick2 := PackedInt64Array([-1, -1])
var _bank_tick: int:
	get: return _bank_tick2[Look.on]
	set(v): Look.put(_bank_tick2, v)
## derived: bank_places() at _bank_tick
var _bank2 := [0, 0]
var _bank: int:
	get: return _bank2[Look.on]
	set(v): _bank2[Look.on] = v
## derived (lane v021-crewwage): the sim tick _psj was counted for (never saved)
var _psj_tick2 := PackedInt64Array([-1, -1])
var _psj_tick: int:
	get: return _psj_tick2[Look.on]
	set(v): Look.put(_psj_tick2, v)
## derived: pub_staff_jobs() at _psj_tick
var _psj2 := [0, 0]
var _psj: int:
	get: return _psj2[Look.on]
	set(v): _psj2[Look.on] = v
## derived (lane cit-idle4 bit 32768): the sim tick _room was judged for (never saved)
var _room_tick2 := PackedInt64Array([-1, -1])
var _room_tick: int:
	get: return _room_tick2[Look.on]
	set(v): Look.put(_room_tick2, v)
## derived: hand_food_room() at _room_tick
var _room2 := [false, false]
var _room: bool:
	get: return _room2[Look.on]
	set(v): _room2[Look.on] = v
## derived (lane cit-perf): the last full check that passed [kind, x, y, tick, world mark]
var _ok_at2 := [[], []]
var _ok_at: Array:
	get: return _ok_at2[Look.on]
	set(v): _ok_at2[Look.on] = v
# derived (lane charter-perf; never saved): the firm sync cache (_firm_sync / _firm_rows). Per handover row: building
# id, owner household, ceil(firm workers / ECON_SCALE), the kind the cap was read for ("" = not yet) and min(cap, that).
var _fs_econ = null
var _fs_snap: Array = []
var _fs_bid := PackedInt64Array()
var _fs_need := PackedInt64Array()
var _fs_want := PackedInt64Array()
var _fs_lv: Array = []           # ... and its level (-1 = a building saved before levels)
var _fs_kind: Array = []
var _fs_set := {}                  # lane fs-econ-4 #4: the handover firms' building ids (derived from _fs_bid, never saved)
## lane fs-econ-4 #4: the sim tick firm_rests last checked the cache for (never saved)
var _fr_tick2 := PackedInt64Array([-1, -1])
var _fr_tick: int:
	get: return _fr_tick2[Look.on]
	set(v): Look.put(_fr_tick2, v)
var _bf_key := -1                  # lane fs-fix-econ #1: tech.done.size() _bf was built for (derived, never saved)
var _bf := PackedInt64Array()      # derived: per resource, the most one unlocked building costs of it
# Profiling (lane cit-perf; tools/citizens_sim.gd --fixture=real): usec of the last tick's parts while prof_on:
# [cit.step, think (commons / crew logs, inside colony.step), cit_place (inside cit.step), landing, think calls,
#  think: room_for, reach, cands; full check: total, enclosed, cut_off, gather, field, colony part]. The probe slots
#  (5..13) time the same memoised calls just before the real one runs them (same answers: attribution only).
# The tool sets prof_clock (a usec counter it owns; nothing in sim/citizens reads a clock itself) and zeroes `prof`
# before each Sim.step. Off (the default) = one static bool test per call; the sim never reads either.
static var prof_on := false
static var probe_on := false      # also run the probe slots (5..13); off = plain timing of slots 0..4
static var prof_clock := Callable()
static var prof := PackedInt64Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])

## Step 1 of turning citizens on: mark the colony (new game: before colony.land, which then skips the old landing
## party; load: after the colony is restored). Returns self.
func pre(p_sim):
	_wsim = weakref(p_sim)
	_wc = weakref(p_sim.colony)
	p_sim.colony.cit_host = self
	return self

## Lane cit-progress (QA 12-10: every citizens play run sat at 0 techs with a crew of 0 all game; public sites are
## built only by the crew or the hero, so the player's first site never finished): a new citizens world opens with
## this many works crew places at the default pay, filled by volunteers at the families' reviews. Old saves keep their
## saved crew (Gov.from_save); Owen can change or fire it on the Government screen (G, Works crew).
const START_CREW := 3
const BANK_DAYS := 6               # lane cit-idle4: days of pay the public food holds for each extra crew place
const PUB_KEEP := 200             # lane cit-idle2: pub_stocked's line (units of the good, over the open sites' need)

## Step 2: the facade (it reads the town centre, so after colony.land).
func attach(saved: Dictionary = {}) -> void:
	var mod: Dictionary = saved.duplicate(true)
	var hs: Dictionary = mod.get("host", {}) if typeof(mod.get("host")) == TYPE_DICTIONARY else {}
	mod.erase("host")
	c.cit = Citizens.new()
	cit.setup(self, int(sim.seed), int(sim.difficulty), mod)
	if not hs.is_empty():
		landed = bool(hs.get("landed", true))
		crate_store = int(hs.get("crate", 0))
		eat_id = int(hs.get("eat", 0))
		var skip = hs.get("commons_skip")
		if typeof(skip) == TYPE_ARRAY:
			for e in skip:
				if typeof(e) == TYPE_ARRAY and e.size() == 2:
					skip_commons(int(e[0]), int(e[1]))
		var ps = hs.get("posts", {})
		if typeof(ps) == TYPE_DICTIONARY:      # saves before net-small: the order they were left in is lost
			for k in ps:
				posts[int(k)] = int(ps[k])
		elif typeof(ps) == TYPE_ARRAY:
			for e in ps:
				if typeof(e) == TYPE_ARRAY and e.size() == 2:
					posts[int(e[0])] = int(e[1])
		var hd = hs.get("held", {})
		if typeof(hd) == TYPE_DICTIONARY:
			for k in hd:
				held[int(k)] = int(hd[k])
		var pn = hs.get("pins", {})      # lane crew-work: saves before it have none
		if typeof(pn) == TYPE_DICTIONARY:
			for k in pn:
				pins[int(k)] = int(pn[k])
	for a in c.agents:
		_fields(a)
	cit_laws_changed()
	c.cit_jobs = bool(cit.jobs_on)   # v0.2.1 jobs: a save's "jobs" key came back in setup (also the lockstep round trip)
	if cit.jobs_on and c.tech != null:
		c.tech.jobs_switch_on()      # lane v021-hooks (J3a hook 2): the jobs tech block on a load (citizens also asks)
	if saved.is_empty():
		cit.gov.crew_slots = START_CREW
		_jobs_new = jobs_new_worlds
		warm_landing()

## v0.2.1 jobs (lane v021-J2): wage jobs and skills on (citizens.jobs_switch_on; idempotent) and the colony's flag
## (Colony.cit_jobs, the one bool test in Colony._work; arms.gd reads it). seed_old: an old save's people get their
## starting skills from their age and job (a new world's landing seeds them in form_landing instead).
func jobs_switch_on(seed_old: bool) -> void:
	cit.jobs_switch_on(seed_old)
	c.cit_jobs = bool(cit.jobs_on)

## v0.2.1 jobs: a world loaded FROM DISK (main.load_game, the world list, the server) while the player's jobs setting
## is on gains wage jobs if it has none yet (an old save, or a citizens world made with the setting off). Never in
## Sim.from_dict: lockstep round-trips every machine's state through it, and two machines' settings may differ.
## No citizens, a chartered town or on == false: nothing.
static func jobs_after_load(p_sim, on: bool) -> void:
	if not on or p_sim == null or p_sim.colony == null:
		return
	var col = p_sim.colony
	if col.cit_host == null or col.cit == null or bool(col.cit.chartered) or bool(col.cit.jobs_on):
		return
	col.cit_host.jobs_switch_on(true)

## Lane cit-bal (landing spike, 1.2-9.5 ms on tick 2 on cloud): the families' first hand-gathering thinks each built
## the commons reach round the crate cold (Colony._gather_reach: region labels and the flood). A new world works them
## out here, at creation, outside any tick. Time only: the memo answers what the tick would have computed.
func warm_landing() -> void:
	for r in COMMONS_KIND:
		c._gather_reach(String(COMMONS_KIND[r]), c.home.x, c.home.y, COMMONS_RADIUS)

## Lane cit-bal: the save key of a world without citizens (it chose off), so that a load can
## tell it from an OLD save (no key at all), which becomes a citizens world (Owen's answer B).
const OFF_SAVE := {"off": 1}
## Old saves become citizens worlds at load (answer B). Default OFF, mirroring Sim.citizens_new_worlds: headless
## tests, tools and the cross-OS replay fixtures load saves exactly as before. The game turns it on (game/main.gd _ready).
static var adopt_old_saves := false
## v0.2.1 jobs (lane v021-J2), the per-world jobs setting. New worlds land with wage jobs and skills on while this is
## true. Default OFF, like Sim.citizens_new_worlds: headless tests, tools and the cross-OS replay fixtures land
## without; game/main.gd new_sim sets it for the one call from the player's setting. A world keeps what it landed with
## (its save's "jobs" key, citizens.to_save); an old save gains jobs only on a disk load (jobs_after_load).
static var jobs_new_worlds := false
var _jobs_new := false             # this world is landing new with jobs (land_town reads it after attach; never saved)
## A STUDY student sits this many ticks at a time at the school; each sit counts STUDY_SIT / DC.WORK_DAY_DIV attended
## (the work-day unit, defs_cit WORK_DAY; cit_take_worked).
const STUDY_SIT := 60
## derived: the colony tick _eng was answered for (never saved)
var _eng_tick2 := PackedInt64Array([-1, -1])
var _eng_tick: int:
	get: return _eng_tick2[Look.on]
	set(v): Look.put(_eng_tick2, v)
## derived: bid -> a CRED_ENG hand works there this tick (lead engineer)
var _eng2 := [{}, {}]
var _eng: Dictionary:
	get: return _eng2[Look.on]
	set(v): _eng2[Look.on] = v
var _aidx := {}                    # derived (lane v021-citperf): agent id -> its last index in c.agents (never saved)
var _away_par = null               # derived (births-fix, cit_par): parents of the people away, read once in a walk
var _apass := 0                    # derived (births-fix, cit_pass): 1 = inside a walk, 2 = and _aidx holds everybody

## Sim.from_dict's one call (lane cit-bal): saved citizens come back; the off marker stays off; no key at all = an old
## save: adopted (below), unless it is a sandbox world (an old sandbox save keeps the old colony) or
## already chartered (an old save signed without citizens: the economy runs its people; the citizens' charter
## handover, lane charter-handover, applies to towns that signed as citizens).
static func on_load(p_sim, saved) -> void:
	if typeof(saved) == TYPE_DICTIONARY:
		if not saved.has("off"):
			new().pre(p_sim).attach(saved)
	elif adopt_old_saves and not bool(p_sim.colony.sandbox) and not (p_sim.colony.econ != null and p_sim.colony.econ.chartered()):
		new().pre(p_sim).adopt()

## An old world switches to self-running citizens (plan section 6 "Old saves", answer B), deterministically:
## every finished home (ascending id) goes to one new household: the people sleeping in it (a.sh, a night save); a home
## they fill to the last bed sheds the higher-id half of its 4+ grown-ups to an empty home (room for children), leaving
## one empty home for the next settler; then people with no bed yet in ascending id, up to all but one bed, then up
## to its beds. Everyone left over: each adult or elder their own household;
## a child joins the first of those (else the smallest household). Every other building stays public; whoever works
## a public building now joins the works crew and keeps the job (crew places = them + one per open public site, at
## most DC.ADOPT_CREW_SPARE). The whole stockpile is public; laws are the defaults (Balanced). Crew pay runs on the first
## step (gov.pay_day 0), so the crew's families eat their own from the start.
func adopt() -> void:
	attach()
	landed = true
	crate_store = 0
	eat_id = 0
	var ags: Array = c.agents.duplicate()
	ags.sort_custom(func(x, y): return int(x.id) < int(y.id))
	var homes: Array = []
	for b in c.buildings:
		if b.done and DC.is_home(String(b.kind)):
			homes.append(b)
	homes.sort_custom(func(x, y): return int(x.id) < int(y.id))
	var taken := {}
	var groups: Array = []
	var home_ids := PackedInt32Array()
	# 1) the people sleeping in each home, up to its beds
	for b in homes:
		var beds: int = int(Levels.row(b).get("beds", 0))
		var g: Array = []
		for a in ags:
			if g.size() >= beds:
				break
			if not taken.has(int(a.id)) and int(a.sh) == int(b.id):
				g.append(int(a.id))
				taken[int(a.id)] = true
		groups.append(g)
		home_ids.append(int(b.id))
	# The split takes an empty home only while another stays empty: the next settler moves into it (adopt proof Hard s2,
	# a variant that also housed pairs: a pair took the last empty house, the next settler had no roof, died in a storm).
	var empty := 0
	for g in groups:
		if g.is_empty():
			empty += 1
	# 2) a home packed to its last bed, with two empty homes left in town, splits: the higher-id half of its grown-ups
	#    (4+ of them) move to the first empty home with a bed to spare. Citizens have a child only with a free bed in
	#    their own home (families._try_conceive) and never trade up a home they exactly fill (choices), so a packed
	#    home would never grow again.
	for hi in homes.size():
		var g: Array = groups[hi]
		if g.size() < int(Levels.row(homes[hi]).get("beds", 0)):
			continue
		var grown: Array = []
		for aid in g:
			if int(_agent(int(aid)).get("ls", Families.ADULT)) != Families.CHILD:
				grown.append(int(aid))
		if grown.size() < 4 or empty < 2:
			continue
		var k: int = grown.size() / 2
		for hj in homes.size():
			if groups[hj].is_empty() and int(Levels.row(homes[hj]).get("beds", 0)) > k:
				for aid in grown.slice(grown.size() - k):
					g.erase(aid)
					groups[hj].append(aid)
				empty -= 1
				break
	# 3) people with no bed yet (ascending id), up to all but one bed of each home, then 4) up to every bed (adopt proof
	#    Chill s3: the one person with no bed filled a 4-bed shelter's last bed while 3 shelters stood empty; that
	#    family's two later conceptions (ticks 67200, 84180) were refused for no free bed at home, 14 people vs 16).
	#    Each one goes, in ascending id, to the home where they add the most children (lane cit-adopt2; _seat_for): an
	#    adult first to a lived-in home with an odd number of adults (one more makes a couple: families._try_conceive
	#    lets a home have as many children on the way as it has couples, and only into its own free beds), else opens
	#    the empty home with the most beds while another home stays empty for the next settler, else joins the lived-in
	#    home with the most free beds. Ties: lowest home id. (Adopt proof Chill s3, a day save, all 7 with no bed: the
	#    old order gave 3 + 3 in two shelters and 1 alone in a house, 15 people vs 16; piling into the biggest home
	#    gave 5 adults in one house with 1 free bed, 14. Now: three couples in three homes with free beds, one empty.)
	for spare in [1, 0]:
		for a in ags:
			if taken.has(int(a.id)):
				continue
			var hi: int = _seat_for(homes, groups, spare, int(a.get("ls", Families.ADULT)) == Families.ADULT)
			if hi >= 0:
				groups[hi].append(int(a.id))
				taken[int(a.id)] = true
	var gi := 0
	while gi < groups.size():            # an empty home stays public
		if groups[gi].is_empty():
			groups.remove_at(gi)
			home_ids.remove_at(gi)
		else:
			gi += 1
	var first_single := -1
	for a in ags:
		if taken.has(int(a.id)) or int(a.get("ls", Families.ADULT)) == Families.CHILD:
			continue
		if first_single < 0:
			first_single = groups.size()
		groups.append([int(a.id)])
		home_ids.append(0)
		taken[int(a.id)] = true
	for a in ags:
		if taken.has(int(a.id)):
			continue
		var to := first_single
		if to < 0:
			to = 0
			for k in groups.size():
				if groups[k].size() < groups[to].size():
					to = k
		if to >= groups.size():
			groups.append([])
			home_ids.append(0)
		groups[to].append(int(a.id))
	var crew := PackedInt32Array()
	for a in ags:
		if int(a.b) == 0 or int(a.get("ls", Families.ADULT)) == Families.CHILD:
			continue
		var wb = c.building(int(a.b))
		if wb != null and wb.done and int(wb.get("own", 0)) == 0:
			crew.append(int(a.id))
	var sites := 0                       # spare crew places only for open public sites: with none, spare places
	for b in c.buildings:                # pulled adults off their families' new farms to sit idle (adopt proof Hard)
		if not b.done and int(b.get("own", 0)) == 0:
			sites += 1
	var stock := PackedInt64Array()
	for r in Defs.RES_COUNT:
		stock.append(int(c.stock[r]))
	cit.adopt(int(c.tick), groups, home_ids, crew,
		mini(DC.CREW_SLOTS_MAX, crew.size() + mini(DC.ADOPT_CREW_SPARE, sites)), stock)

## adopt() step 3: the home (index into homes) for one person with no bed, keeping `spare` beds free; -1 = none has room.
## Couples first (families: only a home's couples have children, and only into its free beds). An adult goes 1) to a
## lived-in home with an odd number of adults (makes a couple), else 2) opens the empty home with the most beds, while
## another home stays empty for the next settler (the spare-bed pass only), else 3) joins the lived-in home with the
## most free beds; a child goes to 3). Last, 4) any empty home. Ties: the lower home id (homes is in ascending id).
## Integer only, no RNG.
func _seat_for(homes: Array, groups: Array, spare: int, adult: bool) -> int:
	var empties := 0
	for g in groups:
		if g.is_empty():
			empties += 1
	var best := -1
	var best_key := -1
	for hi in homes.size():
		var g: Array = groups[hi]
		var beds: int = int(Levels.row(homes[hi]).get("beds", 0))
		if g.size() >= beds - spare:
			continue
		var key: int = beds - g.size()            # free beds (a home has a few dozen at most)
		if not g.is_empty():
			key += 1000
			if adult and _adults(g) % 2 == 1:
				key += 2000
		elif adult and spare > 0 and empties >= 2:
			key += 2000
		if key > best_key:
			best = hi
			best_key = key
	return best

func _adults(ids: Array) -> int:
	var n := 0
	for aid in ids:
		var a = _agent(int(aid))
		if a != null and int(a.get("ls", Families.ADULT)) == Families.ADULT:
			n += 1
	return n

func to_save() -> Dictionary:
	var d: Dictionary = cit.to_save()
	d["host"] = {"landed": landed, "crate": crate_store, "eat": eat_id}
	if not _commons_skip.is_empty():
		d["host"]["commons_skip"] = _commons_skip.duplicate(true)
	if not posts.is_empty():
		d["host"]["posts"] = _posts_rows()     # rows, not a dictionary: saving sorts a dictionary's keys, and _take_post goes by order
	if not held.is_empty():
		d["host"]["held"] = held.duplicate()
	if not pins.is_empty():
		d["host"]["pins"] = pins.duplicate()
	return d

func canonical() -> Array:
	var out := [cit.canonical(), landed, crate_store, eat_id]
	if not held.is_empty():
		var ks: Array = held.keys()
		ks.sort()
		var hv: Array = []
		for k in ks:
			hv.append([int(k), int(held[k])])
		out.append(hv)
	if not pins.is_empty():              # lane crew-work: tagged, and only when set (older hashes unchanged)
		var pk: Array = pins.keys()
		pk.sort()
		var pv: Array = ["pins"]
		for k in pk:
			pv.append([int(k), int(pins[k])])
		out.append(pv)
	# Lane net-small: tagged, and only when set (older hashes unchanged). Both in their own order: it decides what happens.
	if not posts.is_empty():
		out.append(["posts", _posts_rows()])
	if not _commons_skip.is_empty():
		out.append(["commons_skip", _commons_skip])
	return out

## The jobs left open, oldest first: [[building id, jobs], ...].
func _posts_rows() -> Array:
	var rows: Array = []
	for k in posts:
		rows.append([int(k), int(posts[k])])
	return rows

## Once per sim tick, after colony.step (CITIZENS_CONTRACT section 2).
func step(tick: int) -> void:
	if not landed:
		# Lane sbx-cit: an Empty sandbox lands the party as households too (the Developed town landed at creation).
		var l0 := int(prof_clock.call()) if prof_on else 0
		_land()
		if prof_on:
			prof[3] += int(prof_clock.call()) - l0
	if not prof_on:
		cit.step(tick)
		_staff_step(tick)
		if cit.chartered:
			_firm_sync()
		return
	var t0 := int(prof_clock.call())
	cit.prof_clock = prof_clock
	cit.step(tick)
	var t1 := int(prof_clock.call())
	_staff_step(tick)
	if cit.chartered:
		_firm_sync()
	var t2 := int(prof_clock.call())
	prof[0] += t2 - t0
	cit.prof[8] += t2 - t1

# --- Chartered town: the firms' people (lane charter-handover; CITIZENS_CONTRACT 4.4) -----------------------------

## After the charter each family workplace is a firm in the economy (ECON_CONTRACT 3.1a). The town shows its people:
## a firm's building keeps min(cap, ceil(firm workers / ECON_SCALE)) visible workers. Every tick (after the economy's
## hour ran), a few compares per firm; a building over the count lets its highest-id workers go, one under it takes
## idle grown-ups: the owning family's first, then anyone's, ascending id. Nothing here when the counts already match.
## (Lane charter-perf: the rows and each firm's ceil(workers / ECON_SCALE) are cached and rebuilt only when the economy
## state they come from changed (econ.handover_same); the cap is looked up again only when a building's kind or level changes.
## Same rows, same order, same counts as reading them every tick: the results are identical.)
func _firm_sync() -> void:
	var e = c.econ
	if e == null or not e.chartered():
		return
	if not is_same(e, _fs_econ) or not e.handover_same(_fs_snap):
		_firm_rows(e)
	var by: Dictionary = c._by_id      # (= c.building(id) without a call per row)
	for i in _fs_bid.size():
		var b = by.get(_fs_bid[i])
		if b == null or not b.done:
			continue
		var lvl := int(b.get("lv", -1))
		if b.kind != _fs_kind[i] or lvl != _fs_lv[i]:
			_fs_kind[i] = b.kind
			_fs_lv[i] = lvl
			_fs_want[i] = mini(Levels.crew_max(b), _fs_need[i])
		var want: int = _fs_want[i]
		var have := int(b.workers)
		if have > want:
			_firm_shed(int(b.id), have - want)
		elif have < want:
			_firm_take(int(b.id), int(b.get("own", 0)), want - have)   # the owner of today: an heir's family, not the one at the charter

## Rebuilds the firm sync cache from the economy (the rows handover_firms() gives, each firm's people in visible heads).
func _firm_rows(e) -> void:
	_fs_econ = e
	_fs_snap = e.handover_snap()
	_fs_bid.clear()
	_fs_need.clear()
	_fs_want.clear()
	_fs_kind.clear()
	_fs_lv.clear()
	_fs_set.clear()
	var scale := ECON_SCALE
	for row in e.handover_firms():
		var w := 0
		for k in DE.WORK_CLS:
			w += int(e.labor.workers_at(DE.ACC_FIRM + int(row[1]), k))
		_fs_bid.append(int(row[0]))
		_fs_set[int(row[0])] = true
		_fs_need.append((w + scale - 1) / scale)
		_fs_want.append(0)
		_fs_kind.append("")
		_fs_lv.append(-2)

func _firm_shed(bid: int, n: int) -> void:
	var i: int = c.agents.size() - 1
	while i >= 0 and n > 0:
		var a = c.agents[i]
		i -= 1
		if int(a.b) == bid:
			cit_set_job(int(a.id), DC.Job.NONE, 0)
			n -= 1

func _firm_take(bid: int, owner: int, n: int) -> void:
	if owner > 0 and cit.hh.is_alive(owner):
		for aid in cit.hh.members[owner]:
			if n <= 0:
				return
			var a = _agent(int(aid))
			if a != null and _firm_idle(a):
				cit_set_job(int(aid), DC.Job.BUILDING, bid)
				if int(a.b) == bid:
					n -= 1
	for a in c.agents:
		if n <= 0:
			return
		if _firm_idle(a):
			cit_set_job(int(a.id), DC.Job.BUILDING, bid)
			if int(a.b) == bid:
				n -= 1

## Lane econ-food: after the charter, once a day: while the public store holds under 4 meals a person, people out of
## work gather food by hand, as they did before it (one grown-up per ECON_SCALE unemployed, unpaid, at COMMONS_PCT of a
## forager's rate); at 8 meals a person, or once employed, they stop. They still count as idle (_firm_idle), so a firm
## or the works crew hires them away at once. "hg" = sent here (saved with the person).
func hungry_hands() -> void:
	var e = c.econ
	if e == null or not e.chartered():
		return
	var free := 0
	for k in DE.WORK_CLS:
		free += maxi(0, int(e.households.lf(k)) - int(e.households.emp(k)))
	var meals := 0
	for r in Defs.FOOD_EAT_ORDER:
		meals += int(cit.held(0, int(r))) * int(Defs.MEAL_VALUE[r])
	var pop: int = c.population()
	var on := 0
	for a in c.agents:
		if int(a.get("hg", 0)) != 1:
			continue
		if int(a.job) != DC.Job.COMMONS:
			a.erase("hg")
		elif meals >= pop * 8 or on >= free / ECON_SCALE:
			cit.set_job(int(a.id), DC.Job.NONE, 0)
			a.erase("hg")
		else:
			on += 1
	if meals >= pop * 4:
		return
	for a in c.agents:
		if on >= free / ECON_SCALE:
			return
		var hid := int(a.get("hh", 0))
		if hid > 0 and int(a.get("job", 0)) == DC.Job.NONE and _firm_idle(a) and not cit.commons_dry(hid, Defs.Res.FOOD):
			cit.set_job(int(a.id), DC.Job.COMMONS, Defs.Res.FOOD)
			a["hg"] = 1
			on += 1

static func _firm_idle(a) -> bool:
	return int(a.b) == 0 and not a.get("down", false) and int(a.get("gov", 0)) == 0 and Families.can_work(a) \
		and not a.has("fcv")                # v023-freight4: a vessel's crew has a job

# --- v023-freight4: freight vessel crews ---------------------------------------------------------------------------
# A linked freight vessel of a chartered citizens town needs DT.freight_crew(kind) real people before it sails. They
# are hired here, from the same idle grown-ups the firms and the works crew take (_firm_idle: in a household, no job,
# not down, able to work), in agent order: the same people on every peer. A crew member carries "fcv" (vessel id) and
# "fcp" (the home port's building id) and is counted at that port: they walk to it and wait on its ring (the STUDY
# walk) while the vessel sails; they never board (a voyage stays a vessel record, no agent travels). Their wage is
# paid by the line's owner at the economy's day close (freight.crew_set / day_close). Absent in every other world.

## Keeps vessel vid's crew at `need` (0 = let them all go): releases the highest-id extras, hires idle grown-ups in
## agent order for the gap. Returns the heads hired now.
func fr_crew(vid: int, need: int, bid: int) -> int:
	var have := 0
	for a in c.agents:
		if int(a.get("fcv", 0)) == vid:
			have += 1
	var i: int = c.agents.size() - 1
	while have > need and i >= 0:
		var a = c.agents[i]
		i -= 1
		if int(a.get("fcv", 0)) == vid:
			a.erase("fcv")
			a.erase("fcp")
			have -= 1
	if have < need:
		for a in c.agents:
			if have >= need:
				break
			if int(a.get("hh", 0)) > 0 and _firm_idle(a):
				a["fcv"] = vid
				a["fcp"] = bid
				have += 1
	return have

## Vessel vid's hired crew (read only: the jobs board and the vessel line).
func fr_crew_count(vid: int) -> int:
	var n := 0
	for a in c.agents:
		if int(a.get("fcv", 0)) == vid:
			n += 1
	return n

## A crew member waits at their port: walk to its ring, then sit (the STUDY walk, no work-day counted).
func _fr_post(a: Dictionary) -> bool:
	var b = c.building(int(a.get("fcp", 0)))
	if b == null or not bool(b.done):
		return false
	if _by(a, b):
		a.wait = STUDY_SIT
		return true
	var g: Dictionary = c._ring_goals(b)
	if g.is_empty():
		a.wait = STUDY_SIT
		return true
	var to := -1                        # the lowest goal key: no Dictionary-order dependence
	for k in g:
		if to < 0 or int(k) < to:
			to = int(k)
	a.task = {"k": "wander", "s": "go", "t": to}
	return true

# --- Staffing public buildings (lane cit-crew2) -------------------------------------------------------------------

## Lane fix-1222: building b is the state's to staff: no family's ("own") and no company's ("eo", kept by an abandoned one
## until it is let again or pulled down). Colony.set_workers refuses the others, so a staffing pass that picked one
## saw no change and stopped, and every newer public building stayed empty.
static func _state_staffs(b: Dictionary) -> bool:
	return int(b.get("own", 0)) == 0 and not b.has("eo")

## Owen's + / - on a public building (the cit_staff command): the count is his from now on (the auto fill keeps to
## it); at the cap the building is back on auto. A family's building, a site or a gone building: refused with why.
func staff(bid: int, n: int) -> String:
	var col = c
	var b = col.building(bid)
	if b == null:
		return "That building is gone."
	if not b.done:
		return "%s is not finished yet." % Levels.name_of(b)
	if int(b.get("own", 0)) != 0:
		return "A family staffs its own %s." % Levels.name_of(b)
	if b.has("eo"):
		return "A company staffs its own %s." % Levels.name_of(b)
	var cap := Levels.crew_max(b)
	var want := clampi(n, 0, cap)
	if want >= cap:
		held.erase(bid)
	else:
		held[bid] = want
	_psj_tick = -1   # lane v021-crewwage: pub_staff_jobs() recounts (the crew places follow at the next sunrise)
	if want < int(b.workers) or (want == 0 and cit.chartered):   # lane crew-fix: his 0 ends the waiting vacancies too
		posts.erase(bid)
	col.set_workers(bid, want)
	return ""

## Lane v021-crewsim: the Labour minister's econ_set_jobs in a crew-synced town (government.set_jobs; the sunrise's
## crew_posts_sync overwrote the posts he set). posts are the economy's (workers x ECON_SCALE); the building keeps
## ceil(posts / ECON_SCALE) staff through staff() (the Works crew -/+ path, capped at its places), so the crew places
## and the next sunrise follow it. "" = set, else why not (a building with no jobs: the supply crate's camp row).
func pub_jobs_set(bid: int, posts: int) -> String:
	var b = c.building(bid)
	if b == null:
		return "That building is gone."
	if Levels.crew_max(b) <= 0:
		return "%s has no jobs to set." % Levels.name_of(b)
	return staff(bid, (maxi(0, posts) + ECON_SCALE - 1) / ECON_SCALE)

## Lane v021-crewsim: the staff count public building bid keeps (Owen's or the minister's, else its places; 0 when
## it has none). Read only.
func pub_staff_want(bid: int) -> int:
	var b = c.building(bid)
	if b == null:
		return 0
	return int(held.get(bid, Levels.crew_max(b)))

## Lane v021-crewsim: the economy's posts per crew member at a public building (read only).
func pub_jobs_scale() -> int:
	return ECON_SCALE

## A crew member who could take a public job now: on the crew, no job, able to work.
static func _free_crew(a: Dictionary) -> bool:
	return int(a.get("gov", 0)) == 1 and int(a.b) == 0 and Families.can_work(a)

## The message for + at a public building when no crew member is free (the UI shows it; "" = someone is free).
static func no_crew_reason(col) -> String:
	if col == null or col.cit_host == null:
		return ""
	for aid in col.cit.crew_ids():
		var a = col.agent(int(aid))
		if a != null and _free_crew(a):
			return ""
	return NO_CREW

## Crew kept off the public jobs for the public sites: half the crew (rounded up) while a public site is open, so
## the site's goods are fetched or gathered and it gets built (but the first hand of a quarry or mine whose good is
## missing goes before them: _first_hands); none otherwise. After the charter, with only families'
## paid homes growing (births-fix: with every crew member at a job they stood half done for good), just the hands those
## homes can use, never over that half: a grown town nearly always has one growing, and half the crew would never be at
## its jobs. The crew goes to them after every public site and level up (Levels.think_upgrade).
## A town with a launch pad or a space plant (built or not) holds that half only while hands can do something for a site
## (_public_site_work): there a site waits long for goods that somebody has to make first. Every other town keeps v0.3.2's rule.
func staff_keep() -> int:
	var half: int = (cit.crew_ids().size() + 1) / 2
	if _public_site_open() and (not _space_town() or _public_site_work()):
		return half
	return mini(half, _home_hands()) if cit.chartered else 0

func _space_town() -> bool:
	for b in c.buildings:
		if int(b.get("own", 0)) == 0 and (Defs.SPACE_PLANTS.has(b.kind) or Defs.BUILDINGS_SPACE.has(b.kind)):
			return true
	return false

## The builders that the families' paid homes under way can use together (Levels.max_builders of each one's step).
func _home_hands() -> int:
	var n := 0
	for id in c._upg:
		var u = c.building(int(id))
		if u != null and int(u.get("own", 0)) != 0 and u.has("up") and int(u.get("fire", 0)) <= 0 \
				and not c._skip_unreachable(u):
			n += Levels.max_builders(int(u.up))
	return n

## Lane way-words: of the crew kept free for a site, the hands that stay free even while a good is missing: a quarter, one
## at least (so many empty quarries never leave a single builder); a lone crew member may dig, and is free again once the
## good is there.
func _staff_floor(keep: int) -> int:
	var crew: int = cit.crew_ids().size()
	return mini(keep, maxi(int(crew > 1), crew / 4))

const FEW_BIT := 1 << 62              # (above every good's bit) this kind digs, or is an outpost

## Lane way-words: the goods the town waits for, one bit each (1 << good): what the open public sites and level ups still
## need past the public store, and what a public workshop that should be at work has not even one batch of. The store is
## asked once for each kind, and only a workshop that would add a good is looked at closer (the CPU of a big town). On the
## same walk every digger and outpost goes into few, in the order they were built: the rest of the pass looks at those only.
func _goods_missing(few: Array) -> int:
	var col = c
	var ct = cit
	var bits := 0
	_site_need(0, 0)                  # (counts the needs anew when they are not this tick's)
	var need := _need
	for r: int in need:               # only bits are set: the order decides nothing
		if r < Defs.RES_COUNT and int(need[r]) > ct.held(0, r):
			bits |= 1 << r
	var lacks := {}                   # kind -> the goods of one batch the public store is short of, and FEW_BIT
	for b in col.buildings:
		var l: int = lacks.get(b.kind, -1)
		if l < 0:
			l = _batch_lacks(ct, b)
			if String(b.kind) == "outpost" or _digger_kind(String(b.kind)):
				l |= FEW_BIT
			lacks[b.kind] = l
		if l == 0:
			continue
		if l & FEW_BIT != 0:
			few.append(b)
			l &= ~FEW_BIT
		if l & ~bits == 0 or not b.done or not _state_staffs(b) or int(held.get(int(b.id), 1)) <= 0:
			continue
		if Automation._can_work(col, b) and not pub_stocked(b, 3):
			bits |= l
	return bits

## The goods of one batch of b's kind that the public store has too little of, one bit each.
func _batch_lacks(ct, b) -> int:
	var l := 0
	for i in Automation.inputs(b):
		if ct.held(0, int(i[0])) < int(i[1]):
			l |= 1 << int(i[0])
	return l

## Lane way-words: the crew gets to building b, on foot or by boat to the island its outpost stands on. A mine nobody gets
## to (its bridge is gone) gets no first hand and keeps no last one. Read from the marks of _look_way, no search here:
## every building that goes up anywhere makes the ways to all outposts be searched anew (12 ms in one pass before).
func _gets_there(b) -> bool:
	if c._skip_unreachable(b):
		return false
	if int(b.get("cut", 0)) == 0:
		return true
	if String(b.kind) != "outpost":
		var op: int = c.claim_op(b)
		if op <= 0 or int(c.building(op).get("cut", 0)) == 0:
			return false
	return not c.CrewSail.home_ports(c).is_empty()

## Lane way-words: one building a tick, all of them in turn: a digger or an outpost nobody walks to from the crate is
## marked "cut" (kept on the building, so saved and hashed with it), one with a way again loses the mark. At most one
## search a tick, and none while nothing was built on the way.
func _look_way(tick: int) -> void:
	var all: Array = c.buildings
	if all.is_empty():
		return
	var b: Dictionary = all[tick % all.size()]
	if not b.done or not _state_staffs(b) or not (String(b.kind) == "outpost" or _digger_kind(String(b.kind))):
		return
	if c._cut_off(int(b.x), int(b.y), Vector2i(int(b.w), int(b.h))):
		b["cut"] = 1
	elif b.has("cut"):
		b.erase("cut")

## Lane way-words: true for a mine, a quarry or a camp (never a food job, those have their own rule) that digs a good in
## bits and that the crew gets to.
func _digs_of(b, bits: int) -> bool:
	if bits == 0 or not _digger_kind(String(b.kind)):
		return false
	var r: int = Automation.output_res(c, b)
	return r >= 0 and (bits >> r) & 1 == 1 and _gets_there(b)

## Does this kind of building dig at all: it gathers or stands on a deposit, and is no food job.
func _digger_kind(kind: String) -> bool:
	if FOOD_KINDS.has(kind):
		return false
	var d := Defs.bdef(kind)
	return d.has("gather") or bool(d.get("deposit", false))

## Lane way-words (the long space play: outposts stood, their mines had nobody, and the site that waited for the coal kept
## half the crew free for good): the first hand of every finished digger of a missing good, the older building first, each
## with the porter of the outpost it digs for (without him the good stays there); before them the porter where some lies.
## Owen's 0 stays 0. Returns the free crew left.
func _first_hands(free: int, bits: int, least: int, few: Array) -> int:
	var col = c
	var posts := _porter_posts(bits, few)
	if not posts.is_empty():
		for b in few:
			if free > least and posts.has(int(b.id)):
				free -= _first_hand(b)
	for b in few:
		if free <= least:
			break
		if int(b.workers) > 0 or not _digs_of(b, bits) or _first_hand(b) == 0:
			continue
		free -= 1
		var op: int = col.claim_op(b)
		if op > 0 and free > least:
			free -= _first_hand(col.building(op))
	return free

## Its first hand for building b, when it is one the crew may take now: 1 = it has one more, 0 = no.
func _first_hand(b) -> int:
	if not _wants_hand(b) or (c.cit_jobs and not _crew_fits(String(b.kind))):
		return 0
	c.set_workers(int(b.id), 1)
	return int(b.workers)

func _wants_hand(b) -> bool:
	if b == null or int(b.workers) > 0 or not b.done or not _state_staffs(b):
		return false
	if int(held.get(int(b.id), Levels.crew_max(b))) <= 0 or not Automation._can_work(c, b) or pub_stocked(b, 3):
		return false
	return _gets_there(b)

## The outposts whose porter brings a missing good home (a set of building ids): enough of it lies there for a porter to
## set out (Colony._think_porter: half a load), or somebody digs it there now.
func _porter_posts(bits: int, few: Array) -> Dictionary:
	var out := {}
	var col = c
	if bits == 0 or col.op_count() == 0:
		return out
	for b in few:
		if String(b.kind) == "outpost":
			if _lies(b, bits) >= maxi(1, col.Hauling.carry_cap(col, {}) / 2) and _gets_there(b):
				out[int(b.id)] = true
		elif int(b.workers) > 0 and col.claim_op(b) > 0 and _digs_of(b, bits):
			out[int(col.claim_op(b))] = true
	return out

## The biggest pile of a missing good in outpost b's store.
func _lies(b, bits: int) -> int:
	var st: Dictionary = b.get("ostore", {})
	var n := 0
	for r in Defs.RES_COUNT:
		if (bits >> r) & 1 == 1:
			n = maxi(n, int(st.get(r, 0)))
	return n

## Hands for only one of the two, the digger or the porter of its outpost: they take turns. A load lies there: the digger
## makes way for the porter; too little for him to set out, and he carries nothing: he makes way for the digger. One
## change a step; nobody Owen put somewhere is moved.
func _take_turns(bits: int, few: Array) -> void:
	var col = c
	if col.op_count() == 0:
		return
	var posts := _porter_posts(bits, few)
	for b in few:
		var op = col.building(col.claim_op(b)) if b.done and int(b.workers) <= 1 and col.claim_op(b) > 0 else null
		if op == null or not _state_staffs(b) or not _digs_of(b, bits):
			continue
		var from = null
		if int(b.workers) == 1 and _lies(op, bits) >= col.Hauling.carry_cap(col, {}) and _wants_hand(op):
			from = b
		elif int(op.workers) == 1 and not posts.has(int(op.id)) and _wants_hand(b) and _state_staffs(op):
			if _on_the_way(int(op.id)):
				posts[int(op.id)] = true
			else:
				from = op
		if from == null or _pinned_at(int(from.id)) > 0:
			continue
		col.set_workers(int(from.id), 0)
		if _first_hand(op if from == b else b) == 0:
			col.set_workers(int(from.id), 1)
		return

## Somebody at building bid carries a load or fetches one.
func _on_the_way(bid: int) -> bool:
	for a in c.agents:
		if int(a.b) == bid and (int(a.carry) >= 0 or String(a.task.get("k", "")) == "haul"):
			return true
	return false

func _staff_step(tick: int) -> void:
	_look_way(tick)
	if tick % STAFF_TICKS != STAFF_TICKS - 1:
		return
	if not cit.gov.crew_set and cit.idle_mode & 4:
		_crew_auto()
	if cit.crew_ids().is_empty():
		return
	var col = c
	if not pins.is_empty():
		_prune_pins()
	if cit.idle_mode & 16:
		# Lane cit-idle2: a public camp or workshop at its stock line gives back one unpinned hand a step.
		for b in col.buildings:
			if b.done and int(b.workers) > _pinned_at(int(b.id)) and _pub_line(b, 4):
				col.set_workers(int(b.id), int(b.workers) - 1)
	var free := 0
	for aid in cit.crew_ids():
		var a = col.agent(int(aid))
		if a != null and _free_crew(a):
			free += 1
	# Lane cit-food: the public food short of FOOD_DAYS of the crew's pay: food jobs fill first, before the site's
	# free hands and the other jobs, and a food job never gives anyone back for a site.
	var low := food_low()
	# Lane cit-idle3 (bit 64; round 2 measure: s1's public food fell 467 -> 30 while the crew stood at goods jobs and the
	# rations ate the rest): while the public food cannot pay one more crew place (pub_food_short), free crew go to the
	# public food jobs that pay for themselves first, and those never give anyone back for a site. Nobody is moved off
	# another job for it (that stays food_low's).
	var short: bool = not low and (cit.idle_mode & 64) != 0 and pub_food_short()
	if low:
		free = _food_first(free)
	elif short and free > 0:
		free = _food_fill(free)
	var keep := staff_keep()
	var bits := 0
	var few := []                     # the diggers and outposts (_goods_missing)
	if keep > 0:
		bits = _goods_missing(few)
		if bits != 0:
			free = _first_hands(free, bits, _staff_floor(keep), few)
			if free <= _staff_floor(keep):
				_take_turns(bits, few)
	if free < keep:
		# A public site is open and every crew member is at a job: the busiest public building (the newer on a tie)
		# gives one back, so someone fetches, gathers and builds for the site (the old auto-assign's site priority).
		# Lane crew-work: a person Owen put somewhere (cit_post) is never the one given back: only the unpinned count.
		# Lane way-words: nor is the last hand that digs a missing good, or brings it home from an outpost, unless too
		# few are free to build at all.
		var most = _busiest(low or short, bits, few)
		if most == null and bits != 0 and free < _staff_floor(keep):
			most = _busiest(low or short)
		if most != null:
			col.set_workers(int(most.id), int(most.workers) - 1)
		return
	var guard := 0
	while free > keep and guard < 64:
		guard += 1
		var pick = null
		for b in col.buildings:          # fewest workers first, then the older building (ascending id)
			if not b.done or not _state_staffs(b):
				continue
			var want: int = int(held.get(int(b.id), Levels.crew_max(b)))
			if int(b.workers) >= want or not Automation._can_work(col, b) or pub_stocked(b, 3):
				continue
			if col.cit_jobs and not _crew_fits(String(b.kind)):
				continue               # v0.2.1 jobs: no free crew member qualifies here
			if pick == null or int(b.workers) < int(pick.workers):
				pick = b
		if pick == null:
			return
		var before := int(pick.workers)
		col.set_workers(int(pick.id), before + 1)
		if int(pick.workers) == before:
			return
		free -= 1

## Lane cit-idle, the crew places until Owen sets them (measured on bfab8135: 8-12 adults rested with no job while the
## 3 default places were full and 13-19 public jobs stood empty with public food to pay them). Every STAFF_TICKS:
## one more place while every place is taken, every crew member is at a job, a finished public building has a free
## job it can work, the daily bill with it stays within the public food's income (gov.food_income: the last two whole
## days) and the public food covers 2 x FOOD_DAYS of that bill. One fewer (never under START_CREW) when the public
## food falls under FOOD_DAYS of the full places' bill (the reserve) or that bill runs over 3/2 of the income. The gaps
## (income x1 to grow, x3/2 to shrink; reserve x2 to grow, x1 to shrink) are the hysteresis: round 1 swung 32 -> 3.
## Integer only, at most one step a pass.
## Lane cit-idle3 (bit 64; round 2 measure: s1's berries ran out near home at ~100 people, the rations ate the public
## food and the levy-paid crew shrank to 3 under open public farms): while the public food cannot pay one more place
## by the test above (pub_food_short), one more place also opens for a public food job that pays for itself
## (_food_pays: a worker's day there is at least FOOD_PAYS_X x the pay), with no income or reserve test: the job adds
## more meals than its pay takes. The places held by crew at such jobs (_food_crew) leave the shrink's bill.
func _crew_auto() -> void:
	var g = cit.gov
	var n: int = cit.crew_ids().size()
	var pay: int = int(g.crew_pay)
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += cit.held(0, int(r))
	var inc: int = g.food_income()
	var fed: int = g.crew_slots - (_food_crew() if (cit.idle_mode & 64) != 0 else 0)
	if g.crew_slots > START_CREW and (pf < fed * pay * FOOD_DAYS or fed * pay * 2 > inc * 3):
		g.crew_slots -= 1
		return
	if n < g.crew_slots or g.crew_slots >= DC.CREW_SLOTS_MAX or pay <= 0:
		return
	var col = c
	if (g.crew_slots + 1) * pay > inc or pf < (g.crew_slots + 1) * pay * FOOD_DAYS * 2:
		if (cit.idle_mode & 64) == 0 or _food_pick(true) == null:
			return
		for aid in cit.crew_ids():
			var a = col.agent(int(aid))
			if a != null and _free_crew(a):
				return                   # someone on the crew has no job yet
		g.crew_slots += 1                # a public food job that pays for itself (bit 64)
		return
	for aid in cit.crew_ids():
		var a = col.agent(int(aid))
		if a != null and _free_crew(a):
			return                       # someone on the crew has no job yet
	for b in col.buildings:
		if not b.done or not _state_staffs(b):
			continue
		var want: int = int(held.get(int(b.id), Levels.crew_max(b)))
		if int(b.workers) < want and Automation._can_work(col, b) and not pub_stocked(b, 3):
			g.crew_slots += 1
			return

## Lane cit-idle2 (round 2 measure: herd's public food came from the levy on hand gatherers who kept gathering food
## worth nothing more to their fed family; the lane let them rest, and s1 public food fell 955 -> 47 while the crew
## shrank to 3 under ten open public places): the public food could not pay one more works-crew place, by the same
## test _crew_auto grows by (income, and a reserve of 2 x FOOD_DAYS of the bill). No crew pay: never. Per tick cache.
func pub_food_short() -> bool:
	var t: int = int(c.tick)
	if t == _short_tick:
		return _short
	_short_tick = t
	var g = cit.gov
	var pay: int = int(g.crew_pay)
	_short = false
	if pay > 0:
		var pf := 0
		for r in Defs.FOOD_EAT_ORDER:
			pf += cit.held(0, int(r))
		var want: int = (int(g.crew_slots) + 1) * pay
		_short = pf < want * FOOD_DAYS * 2 or want > int(g.food_income())
	return _short

## Lane cit-food (late games ran the public food to ~0: the auto fill put free crew at the emptiest job, food or not,
## so a crew paid in meals sat at sawmills while the forager and farm stood half empty): the public food (every
## edible good, in units as pay_crew pays them) is under FOOD_DAYS days of the crew's pay. No crew or no pay: never.
func food_low() -> bool:
	var bill: int = cit.crew_ids().size() * int(cit.gov.crew_pay) * FOOD_DAYS
	if bill <= 0:
		return false
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += cit.held(0, int(r))
	return pf < bill

## Lane mirror-audit: the end of a step (colony.gd forget_tick): the answers kept for one tick are counted anew.
func forget_tick() -> void:
	_short_tick = -1
	_bank_tick = -1
	_psj_tick = -1
	_room_tick = -1
	_eng_tick = -1
	for i in 2:
		if not _ok_at2[i].is_empty():
			_ok_at2[i] = []

## Lane crew-fix: after the charter the crew's places are counted anew right before a decision that hires or sends home
## (citizens: cit_crew, _crew_refill, _charter_crew_day), so an earlier order's pay in the same tick never decides.
func recount_places() -> void:
	_bank_tick = -1
	_psj_tick = -1

## Lane cit-idle4 (idle_mode bit 1024; round 3 player s1: the crew sat 32/32 full, ~14 adults rested with nothing to
## pay them, while the public food stood at 1212): the crew places the public food can carry. The public food (every
## edible good, in units as pay_crew pays them) over BANK_DAYS days of the pay, capped by the public jobs there are (the
## workers each finished public building that can work and is not at its stock line takes: Owen's + / - count, else
## its cap; ADOPT_CREW_SPARE more while a public site is open) and CREW_SLOTS_MAX. citizens.crew_places() takes the
## larger of this and the places set. 0 = no pay, or no more than the places set. Integer; per tick cache.
func bank_places() -> int:
	var t: int = int(c.tick)
	if t == _bank_tick:
		return _bank
	_bank_tick = t
	_bank = 0
	var g = cit.gov
	var pay: int = int(g.crew_pay)
	if pay <= 0:
		return 0
	var pf := 0
	for r in Defs.FOOD_EAT_ORDER:
		pf += cit.held(0, int(r))
	var by_food: int = mini(DC.CREW_SLOTS_MAX, pf / (pay * BANK_DAYS))
	if by_food <= int(g.crew_slots):
		return 0
	var col = c
	var jobs := 0
	var site := false
	for b in col.buildings:
		if int(b.get("own", 0)) != 0:
			continue
		if not b.done:
			site = true
			continue
		if _state_staffs(b) and Automation._can_work(col, b) and not pub_stocked(b, 3):
			jobs += int(held.get(int(b.id), Levels.crew_max(b)))
	if site:
		jobs += DC.ADOPT_CREW_SPARE
	_bank = mini(by_food, jobs)
	return _bank

## Lane v021-crewwage: the public-building jobs of a chartered town (citizens.crew_places adds them to the places
## set): every finished public building with workers, at Owen's + / - count (cit_staff; 0 = stopped), else its cap.
## A quarry with nothing to cut or no way to its rock (dry) has none. The Works crew tab's "Running public buildings"
## list shows the same (`places` of pub_staff_rows), so the places add up on screen. The treasury pays them (no public-food test after the charter). Integer; per tick cache.
func pub_staff_jobs() -> int:
	var t: int = int(c.tick)
	if t == _psj_tick:
		return _psj
	_psj_tick = t
	_psj = 0
	for b in c.buildings:
		if not _state_staffs(b) or not b.done:
			continue
		if b.kind == "quarry" and int(b.get("dry", 0)) != 0:   # left-fix: a worked-out quarry has no work, so nobody
			continue                                          # is hired for it; its count stays for when it works again
		var cap := Levels.crew_max(b)
		if cap > 0:
			_psj += int(held.get(int(b.id), cap))
	return _psj

## Lane v021-crewwage: the public buildings the crew can staff, ascending id: [{id, kind, name, staff, cap, want,
## set}] (staff = workers now, want = the count kept: Owen's or the cap, set = Owen set it). Read only (UI).
## Lane v021-crewsim: + why = pub_staff_why (the reason a row is under its count; "" when nothing holds it back).
## Lane rock-path: + places = what pub_staff_jobs counts for it: want, or 0 while a quarry is dry (its count is kept).
func pub_staff_rows() -> Array:
	var out: Array = []
	for b in c.buildings:
		if not _state_staffs(b) or not b.done:
			continue
		var d := Defs.bdef(b.kind)
		var cap := Levels.crew_max(b)
		if cap <= 0:
			continue
		var bid := int(b.id)
		out.append({"id": bid, "kind": String(b.kind), "name": Levels.name_of(b), "staff": int(b.workers),
			"cap": cap, "want": int(held.get(bid, cap)), "set": held.has(bid), "why": pub_staff_why(bid),
			"places": 0 if b.kind == "quarry" and int(b.get("dry", 0)) != 0 else int(held.get(bid, cap))})
	out.sort_custom(func(a, b2) -> bool: return int(a.id) < int(b2.id))
	return out

## Lane v021-crewsim (research hut #63 stood at 0 of 2 in the crewwage shots while the farm filled): why public
## building bid has fewer staff than the count it keeps, in the order the staffing pass (_staff_step ->
## Automation._can_work, _crew_fits, staff_keep) tests it. "" = full, stopped by Owen (count 0), not a public
## building, or nothing holds it back (a free crew member takes the post at the next pass, every STAFF_TICKS).
## Read only (the Works crew tab's hint); one walk of the crew at most. The first sentence is what the row shows
## (GovScreen.pub_why_face, 212 art px at 1280x720 and 1920x1080); the rest is on its hover.
func pub_staff_why(bid: int) -> String:
	var b = c.building(bid)
	if b == null or not b.done or not _state_staffs(b):
		return ""
	var d := Defs.bdef(b.kind)
	var cap := Levels.crew_max(b)
	if cap <= 0 or int(b.workers) >= int(held.get(bid, cap)):
		return ""
	if int(b.get("fire", 0)) > 0:
		return "On fire. Nobody works it until the fire is out."
	if c._skip_unreachable(b):
		return "The crew cannot reach it."
	if d.has("craft") and str(d.craft.out) == "research" and c.tech.current == "":
		return "No research chosen: pick one in Research. The crew then staffs it."
	if d.has("gather") and c.gather_tiles(b.kind, b.x, b.y) == 0:
		return "Nothing left to gather round it."
	if b.kind == "quarry" and int(b.get("dry", 0)) == c.DRY_FAR:
		return "The crew cannot get to its rock. Build a quarry closer to the rock."
	if d.get("deposit", false) and c.deposit_left(int(b.get("dep", -1))) <= 0:
		return "Its deposit is worked out."
	if Automation.target_reached(c, b) or pub_stocked(b, 3):
		return "Stocked to its line. The crew works elsewhere until it runs down."
	var kind := String(b.kind)
	var free := 0
	var fits := false
	for aid in cit.crew_ids():
		var a = _agent(int(aid))
		if a != null and _free_crew(a):
			free += 1
			if not fits and (not c.cit_jobs or _post_ok(int(aid), kind)):
				fits = true
	if c.cit_jobs and free > 0 and not fits:
		var q := qual_why(kind)
		if cit.crew_money():
			if not crew_qual_idle(kind).is_empty():
				return q + " Nobody free on the crew has it; the state hires one who does at sunrise."
			return q + " Nobody on the crew or out of work has it."
		return q + " Nobody free on the crew has it."
	if free == 0:
		if cit.crew_money() and cit.crew_ids().size() < cit.crew_places():
			return "All crew are busy; more join at sunrise. The state hires them."
		return "All crew are busy: add crew places above."
	var keep := staff_keep()
	if free <= keep:
		if int(b.workers) == 0 and free > _staff_floor(keep) and _first_wanted(b):
			return ""                  # lane way-words: its first hand comes at the next pass
		return "Free crew finish a building first."
	return ""

## Lane way-words: b digs a good the town waits for, or its porter brings one home.
func _first_wanted(b) -> bool:
	var few := []
	var bits := _goods_missing(few)
	return _digs_of(b, bits) or _porter_posts(bits, few).has(int(b.id))

## Lane v021-crewsim: idle grown-ups (cit_idle_adults) who qualify for a post at kind, ascending id. Read only.
func crew_qual_idle(kind: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	for aid in cit_idle_adults():
		if cit.household_of(int(aid)) > 0 and _post_ok(int(aid), kind):
			out.append(int(aid))
	return out

## Lane v021-crewsim: the open posts at working public buildings that need a qualification nobody free on the crew
## has, ascending id: [[bid, kind, open]]. A free crew member who qualifies is counted against one building only
## (the older first). Only with jobs on; the open posts (teaching, healing) and kinds open to all never show.
## citizens._charter_crew_day hires for these first (the state hires the qualified idle grown-up, not the lowest id).
func crew_qual_gaps() -> Array:
	var out: Array = []
	if not c.cit_jobs:
		return out
	var free: Array = []
	for aid in cit.crew_ids():
		var a = _agent(int(aid))
		if a != null and _free_crew(a):
			free.append(int(aid))
	var bs: Array = []
	for b in c.buildings:
		if b.done and _state_staffs(b):
			bs.append(b)
	bs.sort_custom(func(x, y) -> bool: return int(x.id) < int(y.id))
	for b in bs:
		var kind := String(b.kind)
		if OPEN_POST_KINDS.has(kind) or int(DC.qual_of_kind(kind)[3]) == DC.QM_NONE:
			continue
		var cap := Levels.crew_max(b)
		var open: int = int(held.get(int(b.id), cap)) - int(b.workers)
		if open <= 0 or not Automation._can_work(c, b) or pub_stocked(b, 3):
			continue
		var i := 0
		while i < free.size() and open > 0:
			if _post_ok(int(free[i]), kind):
				free.remove_at(i)
				open -= 1
			else:
				i += 1
		if open > 0:
			out.append([int(b.id), kind, open])
	return out

## Lane v021-crewwage: the grown-ups the state can hire onto the works crew at a chartered sunrise: in a household,
## no job, not on the crew, not down, able to work (the firms' own idle test). Ascending id.
func cit_idle_adults() -> PackedInt32Array:
	var out := PackedInt32Array()
	for a in c.agents:
		if int(a.get("hh", 0)) > 0 and _firm_idle(a):
			out.append(int(a.id))
	out.sort()
	return out

## Lane crew-fix: the idle grown-ups (above) who do no work without a building either: whoever gathers by hand for the
## family, builds its site, fills a bounty or studies is not idle. Free all the same: hungry_hands' gatherers (out of
## work, "hg"), a gatherer who finds nothing (commons_dry) and a job whose site or bounty is gone. Ascending id.
## Cross-fix a4: whoever is raising the family's home a level right now is at work too.
func cit_jobless_adults() -> PackedInt32Array:
	var out := PackedInt32Array()
	for aid in cit_idle_adults():
		var a = _agent(int(aid))
		var jt := int(a.get("jt", 0))
		var busy := false
		match int(a.get("job", 0)):
			DC.Job.COMMONS:
				busy = int(a.get("hg", 0)) != 1 and not cit.commons_dry(int(a.hh), jt)
			DC.Job.SITE:
				var b = c.building(jt)
				busy = b != null and not b.done
			DC.Job.BOUNTY:
				busy = cit.gov.bounty_res(jt) >= 0
			DC.Job.STUDY:
				busy = true
		if not busy and not a.task.has("up"):
			out.append(int(aid))
	return out

## Lane v021-crewwage: after the charter the works crew is paid in money by the economy (WAGE_PUBLIC on the state's
## heads): at each sunrise (citizens._charter_crew_day) the state's public posts are set from the live crew,
## a building's crew x ECON_SCALE and the rest on the camp row (government.sync_crew_rows). Same order on every peer.
func crew_posts_sync() -> void:
	var e = c.econ
	if e == null or not e.chartered():
		return
	var at := {}
	var crew: PackedInt32Array = cit.crew_ids()
	for aid in crew:
		var a = _agent(int(aid))
		var bid := int(a.b) if a != null else 0
		if bid != 0:
			at[bid] = int(at.get(bid, 0)) + 1
	var camp := 0
	for b in c.buildings:
		if b.kind == "crate" and int(b.get("own", 0)) == 0 and (camp == 0 or int(b.id) < camp):
			camp = int(b.id)
	e.gov.sync_crew_rows(at, crew.size(), camp, ECON_SCALE)

## Lane cit-idle4 (idle_mode bit 256; round 3 default s11 Hard: 17 of 18 deaths were newcomer households with no
## home asleep outside while housing_capacity() - population() said beds were free: family beds, and a family home
## sleeps only its own family): the beds a newcomer could sleep in tonight. Every bed in finished public housing (own
## 0), less the people who already need one: each household's members beyond its own finished home's beds (all of them
## with no home of its own) and everyone in no household. Never below 0. Integer; a walk over buildings + households.
func newcomer_beds() -> int:
	return maxi(0, _bed_balance())

## Lane cit-idle4 (bit 256, round 4: player s11 lost 13 people of one homeless household, refilled by the colony's own
## growth settlers marrying into it while the family homes' spare beds said there was room): the people with no bed
## tonight (the shortfall newcomer_beds clamps at 0). Colony.growth_rate waits while it is above 0.
func rough_sleepers() -> int:
	return maxi(0, -_bed_balance())

## Public beds less the people who need one (newcomer_beds above 0, rough_sleepers below).
func _bed_balance() -> int:
	var free := 0
	for b in c.buildings:
		if b.done and int(b.get("own", 0)) == 0:
			free += int(Levels.row(b).get("beds", 0))
	var housed := 0
	var hh = cit.hh
	if hh != null:
		for hid in hh.ids():
			var n: int = int(hh.size_of(hid))
			housed += n
			var bid: int = int(hh.home[hid])
			var hb = c.building(bid) if bid > 0 else null
			var own_beds := 0
			if hb != null and hb.done and int(hb.get("own", 0)) == int(hid):
				own_beds = int(Levels.row(hb).get("beds", 0))
			free -= maxi(0, n - own_beds)
	free -= maxi(0, int(c.agents.size()) - housed)
	return free

## The public food job with room that the auto fill takes next: fewest workers, then the older (ascending id); null =
## none (all full, at Owen's count, or unable to work now). paying (lane cit-idle3): only jobs that pay for themselves.
func _food_pick(paying: bool = false):
	var col = c
	var pick = null
	for b in col.buildings:
		if not b.done or not _state_staffs(b) or not FOOD_KINDS.has(String(b.kind)):
			continue
		var want: int = int(held.get(int(b.id), Levels.crew_max(b)))
		if int(b.workers) >= want or (paying and not _food_pays(b)) or not Automation._can_work(col, b):
			continue
		if pick == null or int(b.workers) < int(pick.workers):
			pick = b
	return pick

## Lane cit-idle3: a worker at public food building b adds more meals than the crew's pay takes (FOOD_PAYS_X).
func _food_pays(b) -> bool:
	var r: int = Automation.output_res(c, b)
	if r < 0 or int(Defs.MEAL_VALUE[r]) <= 0:
		return false
	var u = DC.UNITS_DAY.get(String(b.kind))
	return u != null and int(u[1]) >= FOOD_PAYS_X * int(cit.gov.crew_pay)

## Lane cit-idle3: crew at public food jobs that pay for themselves (their places pay their own way, _crew_auto).
func _food_crew() -> int:
	var n := 0
	for b in c.buildings:
		if b.done and int(b.workers) > 0 and _state_staffs(b) and FOOD_KINDS.has(String(b.kind)) and _food_pays(b):
			n += int(b.workers)
	return mini(n, cit.crew_ids().size())

## Lane cit-idle3 (bit 64): free crew to the public food jobs that pay for themselves, nobody moved. Returns the free
## crew left.
func _food_fill(free: int) -> int:
	var col = c
	var guard := 0
	while free > 0 and guard < 16:
		guard += 1
		var pick = _food_pick(true)
		if pick == null:
			break
		var before := int(pick.workers)
		col.set_workers(int(pick.id), before + 1)
		if int(pick.workers) == before:
			break
		free -= 1
	return free

## The busiest public building with an unpinned worker (the newer on a tie); skip_food = food jobs skipped; digs = the
## missing goods (_goods_missing, with few) whose diggers keep their last hand, and the outposts they come from their only porter.
func _busiest(skip_food: bool, digs := 0, few: Array = []):
	var most = null
	var most_n := 0
	var posts := _porter_posts(digs, few)
	for b in c.buildings:
		if b.done and _state_staffs(b) and int(b.workers) > 0:
			if skip_food and FOOD_KINDS.has(String(b.kind)):
				continue
			if int(b.workers) == 1 and _digs_of(b, digs):
				continue
			if int(b.workers) == 1 and posts.has(int(b.id)):
				continue
			var n := int(b.workers) - _pinned_at(int(b.id))
			if n > 0 and (most == null or n >= most_n):
				most = b
				most_n = n
	return most

## Food first (lane cit-food): free crew fill the open food jobs; none free and a food job still open: the busiest
## other public job gives one (at most one move a step, so nothing churns). Returns the free crew left.
func _food_first(free: int) -> int:
	var col = c
	var moved := false
	var guard := 0
	while guard < 16:
		guard += 1
		var pick = _food_pick()
		if pick == null:
			break
		if free <= 0:
			if moved:
				break
			var most = _busiest(true)
			if most == null:
				break
			var had := int(most.workers)
			col.set_workers(int(most.id), had - 1)
			moved = true
			if int(most.workers) == had:
				break
			free += 1
		var before := int(pick.workers)
		col.set_workers(int(pick.id), before + 1)
		if int(pick.workers) == before:
			break
		free -= 1
	return free

# --- Posts Owen sets (lane crew-work: the cit_post command) -----------------------------------------------------

## Owen puts a crew member at a public building from the Government screen's crew roster (cit_post {aid, bid}).
## They leave their old job (its place opens for the auto fill) and any order, and stay at bid (pinned) until Owen
## moves them, they leave the crew (fired or quit), the building goes or Owen's own - empties it. bid 0 = back to
## auto: the pin and any order go; a job they hold stays theirs until the auto fill needs them elsewhere.
## "" = done, else why not (the sim's event line shows it).
## Lane owen-recs (Owen 12-16: "Add crew always takes any idle adult"): any_fit = the building panel's Add crew
## (cit_post "any"): no skill / credential test, any free hand will do. dry = only say why not (nothing changes),
## and a person not yet on the crew passes the crew test (citizens._post_any enrols them first when it says "").
func cit_set_post(aid: int, bid: int, any_fit := false, dry := false) -> String:
	var col = c
	var a = col.agent(aid)
	if a == null:
		return "That person is gone."
	_fields(a)
	if int(a.get("gov", 0)) != 1 and not dry:
		return "Only the works crew take posts. Hire them in Government (G)."
	if bid == 0:
		if dry:
			return ""
		pins.erase(aid)
		_stop_order(a)
		return ""
	if Families.is_child(a):
		return "Children don't take jobs."
	if bool(a.get("down", false)):
		return "They are hurt and can't work until they heal."
	var b = col.building(bid)
	if b == null:
		return "That building is gone."
	var nm: String = Levels.name_of(b)
	if not b.done:
		return "%s is not finished yet." % nm
	if int(b.get("own", 0)) != 0:
		return "A family staffs its own %s." % nm
	if b.has("eo"):
		return "A company staffs its own %s." % nm
	if c.cit_jobs and not any_fit and int(a.b) != bid and not _post_ok(aid, String(b.kind)):
		return qual_why(String(b.kind))   # v0.2.1 jobs
	var cap := Levels.crew_max(b)
	if dry:
		return "%s is full (%d of %d)." % [nm, int(b.workers), cap] if int(a.b) != bid and int(b.workers) >= cap else ""
	if int(a.b) != bid:
		if int(b.workers) >= cap:
			return "%s is full (%d of %d)." % [nm, int(b.workers), cap]
		_stop_order(a)
		col._release(a)
		if int(a.b) != 0:
			var ob = col.building(int(a.b))
			if ob != null:
				ob.workers -= 1          # their old place opens (the auto fill takes it up)
		a.b = bid
		b.workers += 1
		if held.has(bid) and int(held[bid]) < int(b.workers):
			if int(b.workers) >= cap:
				held.erase(bid)
			else:
				held[bid] = int(b.workers)   # Owen's - count follows the person he just put there
	else:
		_stop_order(a)
	pins[aid] = bid
	return ""

## Is this person at the post Owen set (cit_post)? colony.set_workers skips them when it takes a worker away.
func pinned(a: Dictionary) -> bool:
	return not pins.is_empty() and int(a.b) != 0 and int(pins.get(int(a.id), 0)) == int(a.b)

## The pinned building of a crew member (0 = none, or the pin no longer holds).
func pin_of(aid: int) -> int:
	if pins.is_empty() or not pins.has(aid):
		return 0
	var a = _agent(aid)
	return int(pins[aid]) if a != null and pinned(a) else 0

## set_workers' - had only pinned workers left (Owen's own - on the building): that person goes back to auto.
func unpin(aid: int) -> void:
	pins.erase(aid)

func _pinned_at(bid: int) -> int:
	if pins.is_empty():
		return 0
	var n := 0
	for aid in pins:
		if int(pins[aid]) == bid and pin_of(int(aid)) == bid:
			n += 1
	return n

## Pins that no longer hold go: the person left, left the crew or moved (an order hired them elsewhere), or the
## building is gone, unfinished or a family's.
func _prune_pins() -> void:
	for aid in pins.keys():
		var a = _agent(int(aid))
		var b = c.building(int(pins[aid]))
		if a == null or int(a.get("gov", 0)) != 1 or int(a.b) != int(pins[aid]) or b == null or not b.done \
				or not _state_staffs(b):
			pins.erase(aid)

func _stop_order(a: Dictionary) -> void:
	var s = sim
	var o = s.orders if s != null else null
	if o != null and o.has(int(a.id)):
		o._stop(c, int(a.id))
		o.version += 1

# --- Landing ----------------------------------------------------------------------------------------------------

## The landing party (plan section 5): families from DefsCit.party(difficulty), their supplies in the crate (public),
## the bigger crate, and a finished public campfire on Easy and Normal.
func _land() -> void:
	var p: Dictionary = DC.party(int(sim.difficulty))
	cit.difficulty = int(sim.difficulty)
	crate_store = int(p["crate"])
	var groups := _party(p)
	var sup: Array = p["supplies"]
	for r in Defs.RES_COUNT:
		var n: int = int(sup[r])
		if n > 0:
			c.stock[r] += n
			cit.deposit(0, r, n)
	cit.gov.food_in.fill(0)   # lane cit-idle r2: the landing's supplies are not public food income
	c.eat_timer = Defs.EAT_INTERVAL / maxi(1, c.agents.size())
	if bool(p["campfire"]):
		_land_campfire()
	landed = true
	if _jobs_new:
		jobs_switch_on(false)    # v0.2.1 jobs: before the landing families form (form_landing seeds their skills)
	cit.form_landing(groups)

## The people of party `p` (DefsCit.party) spawned round the crate: one Array of agent ids per family.
func _party(p: Dictionary) -> Array:
	var first: int = c.agents.size()
	c.add_colonists(int(p["people"]))
	var groups: Array = []
	var i := first
	for f in p["families"]:
		var g: Array = []
		for ls in 3:
			for _k in int(f[ls]):
				if i >= c.agents.size():
					break
				var a: Dictionary = c.agents[i]
				i += 1
				_fields(a)
				if ls != Families.ADULT:
					a["ls"] = ls
					a["born"] = DC.arrival_born(int(c.tick), ls, int(a.id), int(sim.seed))
				g.append(int(a.id))
		if not g.is_empty():
			groups.append(g)
	return groups

## v0.3.1 away: a town with nobody left gets a landing party again (Sim._relief): the families and the number a new
## colony gets, people only (no supplies, crate or campfire). Returns how many landed.
func land_again() -> int:
	landed = false               # (_party: they form their households below, not one each as settlers do)
	var groups := _party(DC.party(int(sim.difficulty)))
	landed = true
	if c.agents.is_empty():
		return 0
	cit.form_landing(groups)
	for i in c.agents.size():
		cit.count_stat("arrivals")
	return c.agents.size()

## Lane cit-sbx: the sandbox Developed town (sim/sandbox.gd) lands its own families instead of the party: the
## colonists are already spawned (groups = one Array of agent ids per family); no party supplies, crate or campfire.
func land_town(groups: Array) -> void:
	cit.difficulty = int(sim.difficulty)
	landed = true
	if _jobs_new:
		jobs_switch_on(false)    # v0.2.1 jobs: as _land
	cit.form_landing(groups)

func _land_campfire() -> void:
	for off: Vector2i in c._rings(6):
		if maxi(absi(off.x), absi(off.y)) < 2:
			continue
		var x: int = posmod(c.home.x + off.x, Defs.WORLD_W)
		var y: int = c.home.y + off.y
		if c.placement_error("campfire", x, y) == "":
			var id: int = c.place_checked("campfire", x, y)
			if id > 0:
				c.debug_complete(id)
			return

# --- Events from the colony -------------------------------------------------------------------------------------

## A colonist joined (settler, birth, migrant). parent_aid > 0: the parent's household (arrival: a migrant joining
## its group's first member); 0: a new household.
func added(a: Dictionary, parent_aid: int, arrival: bool = false) -> void:
	_fields(a)
	if landed:
		cit.on_agent_added(int(a.id), parent_aid, arrival)

## The town log's line for a death (colony.note_death, before removed(): the household still knows them). People have no
## names, except the few who earned one (econ/notables.gd).
func died(a: Dictionary, cause: String) -> void:
	var hid: int = cit.household_of(int(a.id))
	var who := "Somebody"
	var r: Dictionary = c.econ.notables.of(int(a.id)) if c.econ != null else {}
	if not r.is_empty():
		who = c.econ.notables.name_of(r)
	elif int(a.get("ls", 0)) == Families.CHILD:
		who = "A child"
	elif int(a.get("ls", 0)) == Families.ELDER:
		who = "An elder"
	cit.log_line("%s%s died (%s)" % [who, " of Family %d" % cit.hh.crest[hid] if hid > 0 else "", cause])

func removed(a: Dictionary) -> void:
	pins.erase(int(a.id))
	cit.on_agent_removed(int(a.id))

## A soldier or letter carrier is a colonist again (ColonyArmy._insert_agent): his family may have joined another
## while he was away, and cit_set_hh reaches only people in colony.agents.
func back(a: Dictionary) -> void:
	_fields(a)
	a["hh"] = cit.household_of(int(a.id))

static func _fields(a: Dictionary) -> void:
	if not a.has("hh"):
		a.merge(AGENT_FIELDS, false)

# --- Colony rules (called by the hooks) ---------------------------------------------------------------------------

## Site permission filter (contract 7): a family supplies and builds its own sites; public sites are the crew's.
static func may_site(a: Dictionary, b: Dictionary) -> bool:
	var own := int(b.get("own", 0))
	if own == 0:
		return int(a.get("gov", 0)) == 1
	return own == int(a.get("hh", 0))

## Lane births: after the charter a family pays the town for its bigger home, so the town's crew works on it too (most
## families have everybody in a job by then, and their homes would stand half done).
func crew_helps(a: Dictionary) -> bool:
	return cit.chartered and int(a.get("gov", 0)) == 1

## Who may take a job at a building through set_workers (the +/- and auto-assign): crew at public buildings only;
## families staff their own buildings through their reviews. v0.2.1 jobs (lane v021-J2): with jobs on, only a crew
## member who qualifies for the kind (DefsCit.QUAL_OF_KIND: skill level and / or credential).
func may_staff(a: Dictionary, b: Dictionary) -> bool:
	if not _state_staffs(b) or int(a.get("gov", 0)) != 1:
		return false
	return not c.cit_jobs or _post_ok(int(a.id), String(b.kind))

## v0.2.1 jobs (lane v021-hooks, J3a hook 6): the teaching and healing posts are open to any crew member (qualifies is
## not asked): a degree needs a lecturer and a lecturer a degree, so gating them would lock the university for good.
## Their staff count (schools.gd) sets the seats and the clinic's care whoever they are. Jobs on only.
const OPEN_POST_KINDS := ["school", "university", "clinic"]

func _post_ok(aid: int, kind: String) -> bool:
	return OPEN_POST_KINDS.has(kind) or cit.jobs_qualifies(aid, kind)

## Lane v021-crewsim: _post_ok for citizens (who makes way for a qualified hand at sunrise).
func cit_post_ok(aid: int, kind: String) -> bool:
	return _post_ok(aid, kind)

## v0.2.1 jobs: why nobody may take kind's job (cit_set_post's refusal): the skill level and / or credential it needs.
static func qual_why(kind: String) -> String:
	var q: Array = DC.qual_of_kind(kind)
	var nm: String = Defs.bdef(kind).name
	var parts := PackedStringArray()
	if int(q[1]) > 0:
		parts.append("%s %d" % [DC.SKILL_NAMES[int(q[0])], int(q[1])])
	var cr := PackedStringArray()
	for i in DC.CRED_NAMES.size():
		if (int(q[2]) & (1 << i)) != 0:
			cr.append(String(DC.CRED_NAMES[i]))
	var either := int(q[3]) == DC.QM_OR
	if not cr.is_empty():       # (the short form where one is enough: "Gathering 40 or a School credential." is cut off in a crew row)
		parts.append(" or ".join(cr) + " credentials" if either else "a " + " or ".join(cr) + " credential")
	var joint := " or " if either else " and "
	return "%s needs %s." % [nm, joint.join(parts)]

## v0.2.1 jobs: a free crew member qualifies for kind (_staff_step skips a building nobody free can take).
func _crew_fits(kind: String) -> bool:
	for aid in cit.crew_ids():
		var a = _agent(int(aid))
		if a != null and _free_crew(a) and _post_ok(int(aid), kind):
			return true
	return false

## Goods a colonist may draw from stock for building b: the owner's share (public for public buildings).
## Lane cit-idle2 (sites first): a finished building (a recipe input, Colony._haul_in) draws only the share past what
## the owner's open sites still need, so idle hands feeding a workshop never take the goods a site waits on (the
## families' idle adults fed the public sawmill the logs the crew gathered for the public storage site).
func avail_for(b: Dictionary, r: int) -> int:
	var own := int(b.get("own", 0))
	var have: int = cit.held(own, r)
	if have <= 0 or not b.done:
		return have
	var keep: int = _site_need(own, r)
	if String(b.kind) == "launch_pad" and own == 0:
		keep -= int(_need_pad.get(r, 0))     # what is kept for the rocket is kept for this pad
	if cit.chartered:
		# Lane fs-econ-3 (qa-1216 #7; fs_econ s23: the town's mason is family 3's firm, and after the charter held()
		# is the one public store for every owner, so it cut the stone the state's tenders bought (store 115 -> 0 on
		# day 2, cut stone 20 -> 77) and the public sites waited on stone 0 for 10 days): a workshop never draws the
		# state's build reserve of an input, nor what the open public sites still need of it.
		if own != 0:
			keep += _site_need(0, r)
		# SPACE pad: a rocket is the state's own work, so it may use the state's reserve. v0.3.1: the stone of a good the town
		# waits for may be drawn too, so it must be carried.
		if String(b.kind) != "launch_pad" and not good_waited_for(b):
			keep += maxi(_state_keep(r), _makers_keep(b, r))
	return have - keep

## Goods the crew may carry to building b's level up. A public one draws the public stock past what the open public
## sites still need, and never leaves the state's reserve lying: that stock is kept for the town's own building, and a
## new site draws it too (panel-1222: a level 4 storage waited on its last steel and concrete for good).
func avail_up(b: Dictionary, r: int) -> int:
	if int(b.get("own", 0)) != 0 and not cit.chartered:
		return avail_for(b, r)              # (after the charter a family has paid for its goods: they lie in the public store)
	var have: int = cit.held(0, r)
	return have if have <= 0 else have - (_site_need(0, r) - int(_need_up.get(r, 0)))

## Lane fs-econ-3: what workshops, research huts and growing homes leave of good r in a chartered citizens town (never a
## meal good: food stays the families' and the crew's), else 0. Lane reserve-cap: a reserve the player set counts in full,
## the charter's as at most one building's worth (Government.reserve_kept).
func _state_keep(r: int) -> int:
	var e = c.econ
	if e == null or e.cit_hand.is_empty() or int(Defs.MEAL_VALUE[r]) > 0 or not e.chartered():
		return 0
	return int(e.gov.reserve_kept(e, c, r))

## Lane fs-fix-econ #1 (play-1216b R7; run1b s7: every public build "short: stone 0/20" from g=132 to g=281 while
## the market held 133 unsold stone d4-d10; run2b s23 the same with 49): in a chartered citizens town the public works
## want on hand of building material r one building's worth (the most any building the town can build now costs of
## r: barracks, outpost and dock 20 stone) plus what the open public sites still need. The state office
## (Government._state_office) buys up to this from the market at market price, paid from the treasury, into the
## public store. 0 outside a chartered citizens town and for meal goods.
func build_want(r: int) -> int:
	if not cit.chartered or r < 0 or r >= Defs.RES_COUNT or int(Defs.MEAL_VALUE[r]) > 0:
		return 0
	var e = c.econ
	if e == null or e.cit_hand.is_empty() or not e.chartered():
		return 0
	return _build_floor(r) + _site_need(0, r)

## The most one building the colony can place now costs of resource r (every catalog with a stock cost; rebuilt
## when research finishes).
func _build_floor(r: int) -> int:
	var tk = c.tech
	var key: int = tk.done.size() if tk != null else 0
	if key != _bf_key or _bf.size() != Defs.RES_COUNT:
		_bf_key = key
		_bf = PackedInt64Array()
		_bf.resize(Defs.RES_COUNT)
		var kinds: Array = []
		for cat in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_ARMY, Defs.BUILDINGS_MODERN, Defs.BUILDINGS_JOBS,
				Defs.BUILDINGS_OUTPOST, Defs.transport_rows()]:
			kinds.append_array(cat.keys())
		# Lane space-test: the launch pad and the plants for its goods, once researched (never in a world without space).
		kinds.append_array(Defs.BUILDINGS_SPACE.keys())
		kinds.append_array(Defs.SPACE_PLANTS)
		for kind in kinds:
			var d: Dictionary = Defs.bdef(String(kind))
			if not bool(d.get("buildable", true)) or (tk != null and not tk.kind_unlocked(String(kind))):
				continue
			var cost: Array = d.get("cost", [])
			for q in mini(cost.size(), Defs.RES_COUNT):
				if int(cost[q]) > _bf[q]:
					_bf[q] = int(cost[q])
	return int(_bf[r])

## What `own`'s open (reachable) sites (and, for the public, level ups) still need of good r, counted once per sim tick (derived, never saved).
func _site_need(own: int, r: int) -> int:
	var t := int(sim.tick)
	if _need_tick != t:
		_need_tick = t
		_mk_tick = -1
		_need.clear()
		_need_up.clear()
		_need_far.clear()
		_need_pad.clear()
		_count_need(_need, _need_up, _need_far, _need_pad)
	if _need.is_empty():
		return 0
	return int(_need.get(own * Defs.RES_COUNT + r, 0))

## Counts that into need (owner * RES_COUNT + good -> units), up_need (the public level ups' part of it) and far_need (the
## public things nobody can walk to just now). Lane space-test: a rocket being built on the town's pad holds back what it
## still takes, as a site does; pad_need is that part of need. Reads only.
func _count_need(need: Dictionary, up_need: Dictionary, far_need: Dictionary, pad_need: Dictionary) -> void:
	var col = c
	for s in col.buildings:
		if s.done:
			if s.has("rk") and int(s.get("own", 0)) == 0 and int(s.get("eo", 0)) <= 0 and Pad.busy(s):
				var off: bool = col._skip_unreachable(s)
				for e in Pad.to_go(s):
					var more: int = int(e[1]) - int(s.inp[e[0]])
					if more > 0 and off:
						far_need[e[0]] = int(far_need.get(e[0], 0)) + more
					elif more > 0:
						need[e[0]] = int(need.get(e[0], 0)) + more
						pad_need[e[0]] = int(pad_need.get(e[0], 0)) + more
			continue
		var far: bool = col._skip_unreachable(s)
		var so := int(s.get("own", 0)) * Defs.RES_COUNT
		if far and so != 0:
			continue
		var cost: Array = Defs.cost_of(s)
		for q in mini(cost.size(), Defs.RES_COUNT):   # cost lists can be shorter than RES_COUNT
			var rem: int = int(cost[q]) - int(s.delivered[q])
			if rem > 0 and far:
				far_need[q] = int(far_need.get(q, 0)) + rem
			elif rem > 0:
				need[so + q] = int(need.get(so + q, 0)) + rem
	# panel-1222: a public level up's goods count too, or the state office sells them as surplus (concrete and
	# steel put in for a level 4 storage went on the market) and the workshops use them up.
	for id in col._upg:
		var u = col.building(int(id))
		if u == null or not u.has("up") or (int(u.get("own", 0)) != 0 and not cit.chartered):
			continue
		var away: bool = col._skip_unreachable(u)
		var step: Array = Levels.step_cost(String(u.kind), int(u.up))
		for q in mini(step.size(), Defs.RES_COUNT):
			var left: int = int(step[q]) - int(u.up_dl[q])
			if left > 0 and away:
				far_need[q] = int(far_need.get(q, 0)) + left
			elif left > 0:
				need[q] = int(need.get(q, 0)) + left
				up_need[q] = int(up_need.get(q, 0)) + left

## Lane cit-idle2 (the full town, measured s1: the public store held 4,700 of 5,745 stored goods (logs, planks, wool,
## cut stone) that only public sites use, so the storage stood full, every family's goods went dry and the crew was
## paid food to make more): a public camp or workshop with no rule set stops (Automation.target_reached) once the
## public store holds PUB_KEEP of its good past what the open public sites still need. Food is never capped (it is the
## crew's pay); a building Owen staffed by hand (held) keeps his count. part 4 = the stop line; part 3 = 3/4 of it,
## the line under which the staffing pass hires again (hysteresis, so a camp near the line never churns its crew).
##
## Lane fs-econ-4 #4: a firm's building in a chartered town also counts as stocked (firm_rests), so its workers stand
## at their posts (Industry.worker_pre: Automation.target_reached) instead of making goods into the public store.
func pub_stocked(b: Dictionary, part: int = 4) -> bool:
	return firm_rests(b) or _pub_line(b, part)

## Kinds whose firm buildings keep working into the public store after the charter. Lane fs-econ-4 #4 kept the food
## chain (farm, forager, ranch, mill, bakery) here because the town eats from the public store; lane fs-fix-econ #3
## lands the families' meal purchases in storage (Households._meal_land; the families' own food since lane econ-owed:
## Citizens.pantry_add, eaten before the public store's), so the economy's food firms are the one source
## of their food too and the list is empty (food made twice otherwise: once by the building, once by the firm).
const FIRM_FOOD_KINDS: Array[String] = []

## Lane fs-econ-4 #4 (fs_econ seeds 31/23/11/7: after the charter every handover firm's building kept its workers
## gathering, milling and crafting into the public store while the economy also counted the same firm's output, so
## each good was made twice): once the town signs, the economy's firm is the one source of a firm building's output.
## Its people (kept at the firm's head count by _firm_sync) stand at their posts: no input is drawn from the public
## store and nothing is made into it (the food chain too since lane fs-fix-econ #3: FIRM_FOOD_KINDS is empty and the
## families' meal purchases land in storage as their own). The firm building ids come from the _firm_sync cache, checked against the economy at most once per
## sim tick (the same check _firm_sync makes, so a loaded game and a running one read the same set).
func firm_rests(b: Dictionary) -> bool:
	if not cit.chartered:
		return false
	var e = c.econ
	if e == null or e.cit_hand.is_empty() or not e.chartered():
		return false
	var t := int(sim.tick)
	if _fr_tick != t:
		_fr_tick = t
		if not is_same(e, _fs_econ) or not e.handover_same(_fs_snap):
			_firm_rows(e)
	return _fs_set.has(int(b.id)) and not FIRM_FOOD_KINDS.has(String(b.kind))

## Lane fs-fix-econ #4 (fs-econ-4: a firm's building read "target reached", which it never set): the building status
## of a firm's building in a chartered town (firm_rests), from its economy firm's state; "" for any other building.
## A read for the panel (Industry.status), never part of the sim's state.
const FIRM_WHY := {DE.FS_BUILDING: "firm setting up", DE.FS_ACTIVE: "firm at work: sells at market",
	DE.FS_MOTHBALL: "firm resting: no buyers", DE.FS_DISTRESS: "firm resting: short of money",
	DE.FS_LIQUIDATING: "firm closing down"}
func firm_why(b: Dictionary) -> String:
	if not firm_rests(b):
		return ""
	var e = c.econ
	for row in e.handover_firms():
		if int(row[0]) == int(b.id):
			return String(FIRM_WHY.get(int(e.firms.status_of(int(row[1]))), "firm resting"))
	return "firm resting"

## The public line (lane cit-idle2), without the firm rule.
func _pub_line(b: Dictionary, part: int) -> bool:
	if (cit.idle_mode & 16) == 0 or int(b.get("own", 0)) != 0 or held.has(int(b.id)):
		return false
	var r: int = Automation.output_res(c, b)
	if r < 0 or int(Defs.MEAL_VALUE[r]) > 0:
		return false
	if _input_reserved(b, part):
		return true
	var h4: int = cit.held(0, r) * 4
	if h4 < PUB_KEEP * part:
		return false              # under the line even with no site need: skips the per-tick site scan (CPU)
	return h4 >= (PUB_KEEP + _site_need(0, r)) * part

## Lane fs-econ-3 (qa-1216 #7; fs_econ seeds 31/23/11/7: the public store's stone fell from 91-136 on day 1 to 0 on
## day 2 while cut stone rose 20 -> 65-113, and stayed 0 through day 10 although the office's stone tenders were all
## delivered: the public mason turned every stone the state bought into cut stone, so a public site needing stone
## never got any): after the charter, a public workshop does not draw an input down past what the state office keeps
## of it (_state_keep) plus what open public sites still
## need. Same hysteresis as the output line: part 4 stops at the line, part 3 rehires only above 4/3 of it.
## v0.3.1: a kiln, cement works or glassworks whose good a public site or level up waits for draws past what the office
## keeps (that stone is kept FOR building); what the open sites need of the input itself still stays.
func _input_reserved(b: Dictionary, part: int) -> bool:
	return input_kept(b, part) >= 0

## v0.3.1: is b the town's own kiln, cement works or glassworks, and does a public site or level up wait for more of its
## good than the store holds? Then it works on past what the state office keeps of its stone and coal (input_kept: its
## people stay; avail_for: the goods are carried in).
func good_waited_for(b: Dictionary) -> bool:
	if not Defs.TOWN_MAKERS.has(String(b.kind)) or int(b.get("own", 0)) != 0 or b.has("eo"):
		return false
	return _good_short(b)

func _good_short(b: Dictionary) -> bool:
	var good: int = Automation.output_res(c, b)
	return good >= 0 and cit.held(0, good) < _site_need(0, good)

## Lane brick-first (v0.3.2 built 40 level 3 buildings where v0.3.1 built 82: the public mason cut the stone the public
## kiln needed, and every level 3 waits for bricks): what workshop b must leave of input r for the town's own kiln,
## cement works and glassworks while public sites wait for their goods. 0 for a workshop whose own good public sites
## lack too (cut stone for a level 3): it works on for that shortage.
func _makers_keep(b: Dictionary, r: int) -> int:
	var n := makers_need(r)
	return 0 if n <= 0 or _good_short(b) else n

## Input r for exactly the units public sites still lack, whole batches, less what already lies in those workshops. Only
## one that stands, may make its good and can have workers counts. Counted once a tick, in a fixed order.
func makers_need(r: int) -> int:
	_site_need(0, r)                       # a new count of the sites makes this one stale
	var t := int(sim.tick)
	if _mk_tick != t:
		_mk_tick = t
		_mk_need.clear()
		_mk_kind.clear()
		for kind: String in Defs.TOWN_MAKERS:          # the last one found names it: bricks before concrete before glass
			var craft: Dictionary = Defs.bdef(kind).craft
			var good := int(craft.out)
			var miss: int = _site_need(0, good) - cit.held(0, good)
			if miss <= 0:
				continue
			var stands := false
			var has := {}
			for b in c.buildings:
				if b.kind != kind or not _may_make(b):
					continue
				stands = true
				miss -= int(b.out[good])
				for row in craft.ins:
					has[int(row[0])] = int(has.get(int(row[0]), 0)) + int(b.inp[int(row[0])])
			if not stands or miss <= 0:
				continue
			var batches: int = (miss + int(craft.out_n) - 1) / int(craft.out_n)
			for row in craft.ins:
				var ri := int(row[0])
				var n: int = batches * int(row[1]) - int(has[ri])
				if n > 0:
					_mk_need[ri] = int(_mk_need.get(ri, 0)) + n
					_mk_kind[ri] = kind
	return int(_mk_need.get(r, 0))

## Can this kiln, cement works or glassworks of the town's own work at all: finished, no fire, a way to it, no player's
## stop line reached, and people in it or allowed in.
func _may_make(b: Dictionary) -> bool:
	if not b.done or not _state_staffs(b) or int(b.get("fire", 0)) > 0 or c._skip_unreachable(b):
		return false
	var stop := int(b.get("target", 0))
	if stop > 0 and int(c.stock[Automation.output_res(c, b)]) >= stop:
		return false
	return int(b.workers) > 0 or int(held.get(int(b.id), 1)) > 0

## The workshop b leaves input r for, "" = the town keeps it for its building anyway (the words on b's card).
func kept_for(b: Dictionary, r: int) -> String:
	var kept: int = _state_keep(r) + _site_need(0, r)
	if _makers_keep(b, r) <= 0 or (kept > 0 and cit.held(0, r) <= kept):
		return ""
	return String(_mk_kind.get(r, ""))

## The input the town keeps from b's workers (a resource), -1 = none.
func input_kept(b: Dictionary, part: int = 4) -> int:
	if not cit.chartered:
		return -1
	var wanted := good_waited_for(b)
	for row in Automation.inputs(b):
		var ri: int = int(row[0])
		var k: int = _state_keep(ri) if ri >= 0 and ri < Defs.RES_COUNT else 0
		if wanted:
			k = 0
		else:
			k = maxi(k, _makers_keep(b, ri))
		var line: int = k + _site_need(0, ri)      # lane brick-first: what open sites need stays at a reserve of 0 too
		if line > 0 and cit.held(0, ri) * part <= line * 4:
			return ri
	return -1

## Who owns what a b-0 gatherer just picked up: the task's "co" (commons: the family; crew: public), else public.
static func yield_owner(a: Dictionary) -> int:
	return int(a.task.get("co", 0))

## Extra storage while citizens are on (the party's bigger crate `crate_store`, each finished home's pantry
## DefsCit.PANTRY) is added by colony.capacity() in its one walk over the buildings (lane cit1b).

## The family's own home for the night (before any free bed or campfire), else null.
func home_of(a: Dictionary):
	var h := int(a.get("hh", 0))
	if h <= 0 or cit.hh == null or not cit.hh.is_alive(h):
		return null
	var bid: int = int(cit.hh.home[h])
	var b = c.building(bid) if bid > 0 else null
	return b if b != null and b.done else null

## The family home's id for a.sh after a night (0 = none): people keep their own bed through the day.
func home_bid(a: Dictionary) -> int:
	var b = home_of(a)
	return int(b.id) if b != null else 0

## A housing building this colonist may sleep in: public ones, or their family's.
static func may_sleep(a: Dictionary, b: Dictionary) -> bool:
	var own := int(b.get("own", 0))
	return own == 0 or own == int(a.get("hh", 0))

## Before the job: hand gathering (commons) for its family, and the crew's public log gathering when no public site
## is open. True = a task was handed out.
func think(a: Dictionary) -> bool:
	if not prof_on:
		return _think(a)
	var t0 := int(prof_clock.call())
	var ok := _think(a)
	prof[1] += int(prof_clock.call()) - t0
	prof[4] += 1
	return ok

func _think(a: Dictionary) -> bool:
	if a.has("fcv") and _fr_post(a):   # v023-freight4: a vessel's crew waits at its port
		return true
	var job := int(a.get("job", 0))
	if job == DC.Job.COMMONS:
		if idle_capped(c):
			return true
		return _commons_task(a, int(a.get("jt", 0)), int(a.get("hh", 0)))
	if job == DC.Job.CREW and a.b == 0 and not posts.is_empty() and _take_post(a):
		return false               # back at the public job a crew member left: the colony's worker think runs now
	if job == DC.Job.CREW and a.b == 0:
		# Lane perf-city2: this tick's idle searches are used up: _crew_gather (a walk over every building) could only
		# end in idle_capped's "handled" (r >= 0) or in "no task" (r < 0), and Colony._think, with a.b still 0, returns
		# at its own _idle_left == 0 test after a false: nothing happens either way, so skip the walk.
		if int(c._idle_left) == 0:
			return false
		# v0.2.1 crew: the army jobs (restock, turret ammo, wall upgrades) come before the crew's hand gathering, as
		# they come first in Colony._think_idle; O(1) when the colony has none. One idle search spent, as there.
		if c.think_army(a):
			idle_capped(c)
			return true
		var r := _crew_gather()
		if r < 0:
			return false
		if idle_capped(c):
			return true
		if (cit.idle_mode & 2048) != 0:
			return _crew_hand(a, r)
		return _commons_task(a, r, 0)
	if job == DC.Job.BOUNTY:         # lane gov-laws: by hand for Owen's bounty; the load is the bounty's (citizens.deposit)
		var hid := int(a.get("hh", 0))
		var jt := int(a.get("jt", 0))
		var br: int = cit.gov.bounty_res(jt)
		if br < 0 or hid <= 0:
			return false
		if idle_capped(c):
			return true
		return _commons_task(a, br, hid, -(jt * DC.BOUNTY_CO + hid))
	if job == DC.Job.STUDY:          # v0.2.1 jobs (lane v021-J2): at school through the working day
		return _study(a, int(a.get("jt", 0)))
	return false

## v0.2.1 jobs: a STUDY student (jt = the school's building id; any kind, never named here) walks to the school and
## sits there through the working day like a posted worker, STUDY_SIT ticks at a time, each sit counted as
## STUDY_SIT / DC.WORK_DAY_DIV attended (a.wk, read by cit_take_worked). Not a worker: a.b stays 0, the building's
## worker count is untouched, nothing is
## made. Night and storms send them in as everyone (Colony._tick_agent). jt 0, or the school gone or unfinished:
## they stay home (by their bed, nothing counted).
func _study(a: Dictionary, bid: int) -> bool:
	var b = c.building(bid) if bid != 0 else null
	var at_school: bool = b != null and bool(b.done)
	if not at_school:
		b = c.building(int(a.sh)) if int(a.sh) != 0 else null
		if b == null:
			a.wait = STUDY_SIT
			return true
	if _by(a, b):
		a.wait = STUDY_SIT
		if at_school:                   # lane v021-hooks: on the work-day scale (DC.WORK_DAY: 15 a sit, 3150 a day)
			a["wk"] = int(a.get("wk", 0)) + STUDY_SIT / DC.WORK_DAY_DIV
		return true
	var g: Dictionary = c._ring_goals(b)
	if g.is_empty():
		a.wait = STUDY_SIT
		return true
	var to := -1                        # the lowest goal key: no Dictionary-order dependence
	for k in g:
		if to < 0 or int(k) < to:
			to = int(k)
	a.task = {"k": "wander", "s": "go", "t": to}
	return true

## a stands on b's ring or inside it (tile terms; the world wraps in x).
static func _by(a: Dictionary, b: Dictionary) -> bool:
	var dx: int = posmod(int(a.x) / Defs.SUB - int(b.x) + 1, Defs.WORLD_W)
	var ty: int = int(a.y) / Defs.SUB
	return dx <= int(b.w) + 1 and ty >= int(b.y) - 1 and ty <= int(b.y) + int(b.h)

## v0.2.1 jobs (lane v021-J2), Colony._work's one hook while Colony.cit_jobs: the tick counts as worked (a.wk), the
## worker's skill scales the output (a.sk, cit_set_skill_pct: 100 = the old output) and a factory in
## DC.LEAD_ENG_KINDS with no Engineering-degree hand runs at DC.LEAD_MISSING_PCT. Integer only.
func work_jobs(a: Dictionary, t: Dictionary, prod: int) -> int:
	a["wk"] = int(a.get("wk", 0)) + 1
	if a.has("sk"):
		prod = prod * int(a.sk) / 100
	var bid := int(a.b)
	if bid != 0 and String(t.get("k", "")) != "build":
		var b = c.building(bid)
		if b != null and DC.LEAD_ENG_KINDS.has(String(b.kind)) and not _eng_at(bid):
			prod = prod * DC.LEAD_MISSING_PCT / 100
	return prod

## Someone holding the Engineering credential works at bid (a.b), answered once a tick per building (the agents in
## their fixed list order; a load answers the same at the same tick).
func _eng_at(bid: int) -> bool:
	var tk := int(c.tick)
	if tk != _eng_tick:
		_eng_tick = tk
		_eng.clear()
	if _eng.has(bid):
		return bool(_eng[bid])
	var ok := false
	for o in c.agents:
		if int(o.b) == bid and cit.sk.has_cred(int(o.id), DC.CRED_ENG):
			ok = true
			break
	_eng[bid] = ok
	return ok

## v0.2.1 jobs contract (jobs.take_worked): the ticks aid worked (Colony._work) or sat at school since the last take;
## the counter resets. 0 for a gone agent.
func cit_take_worked(aid: int) -> int:
	var a = _agent(aid)
	if a == null or not a.has("wk"):
		return 0
	var n := int(a.wk)
	a.wk = 0
	return n

## v0.2.1 jobs contract (jobs.credit): aid's output in per cent (skills.out_pct; 100 = the old output), kept on the
## agent as a.sk (saved and hashed with the agent; only ever set with jobs on).
func cit_set_skill_pct(aid: int, pct: int) -> void:
	var a = _agent(aid)
	if a != null:
		a["sk"] = pct

## Lane gov-laws, the work-day law: Colony._work scales every citizen's output by this (short 85 / normal 100 / long
## 115 per cent, DefsCit.WORK_DAY_PCT).
func work_pct() -> int:
	return cit.gov.wpct

## Lane gov-laws: copy the two laws the colony's hot paths read (Colony.cit_wpct / cit_fires: plain fields, so a
## default world pays one int / bool test, not a call). On attach (new game and load) and after every law change.
func cit_laws_changed() -> void:
	c.cit_wpct = int(cit.gov.wpct)
	c.cit_fires = bool(cit.gov.fires)

## Lane gov-laws, the night-work law "fires": at the dusk call a colonist keeps working when their workplace is a
## finished building within Defs.WARM_RADIUS of a finished campfire. Never in a storm (or its warning), never the
## downed, children, or someone already sheltering; "home" (the default) sends everyone in as before.
func works_late(a: Dictionary) -> bool:
	if not cit.gov.fires or a.down or int(a.b) == 0 or int(a.get("ls", 0)) == Families.CHILD:
		return false
	if String(a.task.get("k", "")) == "shelter":
		return false
	if sim.weather_on:   # lane sun-l3: the storm over this colony's home (0 = here), not the old world-wide clock
		var due := Weather.storm_eta(sim, int(c.home.x), int(c.home.y))
		if c.storm_now or (due >= 0 and due <= Defs.STORM_CALL):
			return false
	elif sim.storm_t > 0 or sim.storm_next - sim.tick <= Defs.STORM_CALL:
		return false
	if _lit_tick != int(sim.tick):
		_lit_tick = int(sim.tick)
		_lit = {}
		var fires: Array = c.campfire_tiles()
		if not fires.is_empty():
			for b in c.buildings:
				if not b.done:
					continue
				var at := Vector2i(int(b.x), int(b.y))
				for f in fires:
					if Defs.tile_dist(at, f) <= Defs.WARM_RADIUS:
						_lit[int(b.id)] = true
						break
	return _lit.has(int(a.b))

## What a free crew member gathers by hand for the public (-1 = nothing: the colony's own idle think supplies and
## builds public sites from the public stock, feeds public workshops, hauls). No public site open: logs, as before.
## Lane cit-crew2 (the crew stood idle while a public site waited on goods the public did not have): a site, then a
## staffed public workshop, short of a good the public holds none of and hands can gather (logs, stone, food) gets it
## gathered; a site the crew can supply or build now comes first.
func _crew_gather() -> int:
	var col = c
	var short := -1
	var any_site := false
	for b in col.buildings:
		if b.done or int(b.get("own", 0)) != 0 or col._skip_unreachable(b):
			continue
		any_site = true
		var cost: Array = Defs.cost_of(b)
		var need := false
		for r in Defs.RES_COUNT:
			var rem: int = int(cost[r]) - int(b.delivered[r]) - int(b.incoming[r])
			if int(b.delivered[r]) < int(cost[r]):
				need = true
			if rem <= 0:
				continue
			if mini(int(col.stock[r]) - int(col.stock_reserved[r]), cit.held(0, r)) > 0:
				return -1              # the crew can carry some there now
			if short < 0 and COMMONS_KIND.has(r):
				short = r
		if not need:
			return -1                  # supplied: the crew builds it
	if not any_site:
		if food_low():
			return Defs.Res.FOOD       # lane cit-food: every job full and the public food short: berries by hand
		short = -1
		for b in col.buildings:        # a staffed public workshop out of its input, none in the public stock
			if not b.done or int(b.get("own", 0)) != 0 or int(b.workers) <= 0:
				continue
			var d: Dictionary = Defs.bdef(b.kind)
			if not d.has("recipe"):
				continue
			var ri: int = int(d.recipe["in"])
			if int(b.inp[ri]) + int(b.inp_inc[ri]) <= 0 and COMMONS_KIND.has(ri) and cit.held(0, ri) <= 0:
				return ri
		return Defs.Res.LOGS
	return short

## Lane cit-idle4 (idle_mode bit 2048; round 4 player s1: ~7 of the crew stood still by day, no public site open and
## no log tile within COMMONS_RADIUS of the crate): a free crew member's hand work for the public. The good the crew
## needs first, then CREW_HAND_ORDER; each as far as COMMONS_FAR_RADIUS (_commons_task, hid 0). A good with room but
## no tile anywhere is marked dry for the crew (hid 0) a while, so the next free hand skips the search. True = a task.
func _crew_hand(a: Dictionary, r: int) -> bool:
	for k in CREW_HAND_ORDER.size() + 1:
		var g: int = r if k == 0 else int(CREW_HAND_ORDER[k - 1])
		if k > 0 and g == r:
			continue
		if _hand_stocked(g):
			continue
		if cit.commons_dry(0, g):
			if g == Defs.Res.FOOD and _crew_food_home(a):
				return true
			continue
		if _commons_task(a, g, 0):
			return true
		if c.room_for(g) > 0:
			cit.mark_dry(0, g, COMMONS_FOOD_DRY_TICKS if g == Defs.Res.FOOD else COMMONS_DRY_TICKS, false)
	return false

## Lane econ-levels: after the charter, with no berries left round the crate, a crew member picks near their own home, as
## the out-of-work gatherers do (hungry_hands). Before, every free crew hand shared the crate's one dry mark: six people
## hired against a food shortage stood still while the berries by their homes hung, and the town ate less than before.
## The load is the public's (citizens.deposit) and the pace the crew's own, as round the crate.
func _crew_food_home(a: Dictionary) -> bool:
	var hid := int(a.get("hh", 0))
	if not cit.chartered or hid <= 0 or home_of(a) == null or not _commons_task(a, Defs.Res.FOOD, hid):
		return false
	a.task.erase("cm")
	a.task.co = 0
	return true

## Lane cit-idle4 (idle_mode bit 16384; round 4c measure: free crew hands gathered logs whenever there was room, the
## public logs reached 4,380 on player s1 and 15,941 on default s7, the town storage stood full all game and every
## family's hand gathering was marked dry): the crew's hand work skips a building good the public already holds
## PUB_KEEP of over the open sites' need (pub_stocked's line). Food is never stocked here: it is eaten.
func _hand_stocked(g: int) -> bool:
	if (cit.idle_mode & 16384) == 0 or int(Defs.MEAL_VALUE[g]) > 0:
		return false
	var h: int = cit.held(0, g)
	if h < PUB_KEEP:
		return false              # under the line even with no site need: skips the per-tick site scan (CPU)
	return h >= PUB_KEEP + _site_need(0, g)

## Lane cit-idle4 (idle_mode bit 32768; round 4c player s1: 13 adults a day rested with nothing worth doing, the food
## plentiful, while herd's hands kept gathering): the town's storage has room for hand-gathered food, under three
## quarters full (a quarter stays for the goods the sites and workshops need). choices._next_work. Per tick cache
## (capacity() walks the buildings).
func hand_food_room() -> bool:
	var t: int = int(c.tick)
	if t == _room_tick:
		return _room
	_room_tick = t
	var col = c
	var cap: int = int(col.capacity())
	_room = cap > 0 and int(col.stock_total()) + int(col.storage_incoming) < cap * 3 / 4
	return _room

## Lane cit-perf (the dawn burst): with citizens on, a hand-gathering think and a child's play think count against
## the colony's idle searches a tick (Colony.IDLE_THINKS_PER_TICK, a count, never time); past it the person looks
## again next tick (the caller returns "handled" with no task). Outside Colony.step (_idle_left -1): no limit.
static func idle_capped(col) -> bool:
	if int(col._idle_left) == 0:
		return true
	if int(col._idle_left) > 0:
		col._idle_left = int(col._idle_left) - 1
	return false

## Lane cit-bal (adoption proof: public buildings emptied as crew changed jobs): a free crew member takes a
## public job one who left the crew left open, at the lowest building id first (cross-fix a1: a load gives the keys in
## another order than they were filled in). Posts at gone, unfinished or full buildings lapse; after the charter also at
## a building that has all the people the player's count allows (lane crew-fix: 0 = nobody).
func _take_post(a: Dictionary) -> bool:
	var ids: Array = posts.keys()
	ids.sort()
	for bid in ids:
		var b = c.building(int(bid))
		if b == null or not b.done or not _state_staffs(b) or int(b.workers) >= Levels.crew_max(b) \
				or (cit.chartered and int(b.workers) >= pub_staff_want(int(bid))):
			posts.erase(bid)
			continue
		if b.kind == "quarry" and int(b.get("dry", 0)) != 0:   # cross-fix a6: no work there now; the job waits
			continue
		posts[bid] = int(posts[bid]) - 1
		if int(posts[bid]) <= 0:
			posts.erase(bid)
		c._release(a)
		a.b = int(bid)
		b.workers += 1
		return true
	return false

func _post_left(b) -> void:
	if b != null and b.done and _state_staffs(b):
		posts[int(b.id)] = int(posts.get(int(b.id), 0)) + 1

## Lane way-words: a site on fire or one nobody can walk to just now keeps nobody free (like _home_hands and _site_need).
func _public_site_open() -> bool:
	for b in c.buildings:
		if not b.done and int(b.get("own", 0)) == 0 and int(b.get("fire", 0)) <= 0 and not c._skip_unreachable(b):
			return true
	for id in c._upg:              # panel-1222: a public level up needs free hands the same way
		var u = c.building(int(id))
		if u != null and int(u.get("own", 0)) == 0 and int(u.get("fire", 0)) <= 0 and not c._skip_unreachable(u):
			return true
	return false

## Lane space-open: an open public site (or level up) free hands can serve now: its goods are all there or on their way,
## or the public store has one of them, or hands gather it. A site that only waits for goods somebody must make first held
## half the crew free for ever, and the empty quarries and mines never made them.
func _public_site_work() -> bool:
	for b in c.buildings:
		if not b.done and int(b.get("own", 0)) == 0 and not c._skip_unreachable(b) \
				and _hands_serve(b, Defs.cost_of(b), b.delivered, b.incoming, false):
			return true
	for id in c._upg:              # panel-1222: a public level up needs free hands the same way
		var u = c.building(int(id))
		if u != null and u.has("up") and int(u.get("own", 0)) == 0 and not c._skip_unreachable(u) \
				and _hands_serve(u, Levels.step_cost(String(u.kind), int(u.up)), u.up_dl, u.up_inc, true):
			return true
	return false

func _hands_serve(b: Dictionary, cost: Array, got: Array, inc: Array, up: bool) -> bool:
	var waits := false
	for r in cost.size():
		if int(got[r]) >= int(cost[r]):
			continue
		waits = true
		if int(inc[r]) > 0 or (not up and COMMONS_KIND.has(r) and not cit.commons_dry(0, r)):
			return true                    # _crew_gather gathers for sites, never for a level up
		if mini(int(c.stock[r]) - int(c.stock_reserved[r]), avail_up(b, r) if up else avail_for(b, r)) > 0:
			return true
	return not waits

func skip_commons(tk: int, until: int) -> void:
	if _commons_skip.size() >= COMMONS_SKIP_MAX:
		_commons_skip.pop_front()
	_commons_skip.append([tk, until])

func _commons_task(a: Dictionary, r: int, hid: int, co: int = 0) -> bool:
	var kind: String = COMMONS_KIND.get(r, "")
	if probe_on:
		var q0 := int(prof_clock.call())
		c.room_for(r)
		prof[5] += int(prof_clock.call()) - q0
	if kind == "":
		return false
	if hid > 0 and cit.commons_dry(hid, r):
		return false              # lane cit-idle: marked dry, the family's review moves them on; the idle think meanwhile
	if c.room_for(r) <= 0:
		if hid > 0:
			# lane cit-idle: no room for it: other work at the family's next clock review (an event review at once
			# churned the jobs: storage frees and fills again within a review period); hauling meanwhile
			cit.mark_dry(hid, r, COMMONS_FULL_TICKS, false)
		return false
	var anchor: Vector2i = c.home
	var hb = home_of(a) if hid > 0 else null
	if hb != null:
		anchor = Vector2i(int(hb.x), int(hb.y))
	var key: int = hid * 8 + r
	var sb = _commons.get(key)
	if sb == null or int(sb.x) != anchor.x or int(sb.y) != anchor.y:
		var sz: Vector2i = Defs.bdef(kind).size
		sb = {"id": COMMONS_ID + key, "kind": kind, "x": anchor.x, "y": anchor.y, "w": sz.x, "h": sz.y, "skip": _commons_skip}
		_commons[key] = sb
	if probe_on:
		var p0 := int(prof_clock.call())
		c._gather_reach(kind, anchor.x, anchor.y, COMMONS_RADIUS)
		var p1 := int(prof_clock.call())
		c._gather_cands(2 * int(sb.id), c.center(sb), COMMONS_RADIUS, c._gather_tab(kind, false))
		var p2 := int(prof_clock.call())
		prof[6] += p1 - p0
		prof[7] += p2 - p1
	var tk: int = c._find_gather(sb, Defs.bdef(kind).gather, COMMONS_RADIUS)
	if tk < 0 and ((hid > 0 and r == Defs.Res.FOOD and (cit.idle_mode & 128) != 0)
			or (hid == 0 and co == 0 and (cit.idle_mode & 2048) != 0)):
		# Lane cit-idle3 (bit 128; s1 round 2: at ~100 people every family's berries within COMMONS_RADIUS of home were
		# gone): look as far as COMMONS_FAR_RADIUS before the food is marked dry.
		var fb = _commons_far.get(key)
		if fb == null or int(fb.x) != anchor.x or int(fb.y) != anchor.y:
			var fz: Vector2i = Defs.bdef(kind).size
			fb = {"id": COMMONS_FAR_ID + key, "kind": kind, "x": anchor.x, "y": anchor.y, "w": fz.x, "h": fz.y, "skip": _commons_skip}
			_commons_far[key] = fb
		tk = c._find_gather(fb, Defs.bdef(kind).gather, COMMONS_FAR_RADIUS)
	if tk < 0:
		if hid > 0:
			cit.mark_dry(hid, r, COMMONS_FOOD_DRY_TICKS if r == Defs.Res.FOOD else COMMONS_DRY_TICKS)    # lane cit-idle: none of it in reach of home
		return false
	c.reserved[tk] = a.id
	a.task = {"k": "gather", "s": "go", "b": 0, "t": tk, "co": co if co != 0 else hid}   # co < 0: a bounty load
	if hid > 0:
		a.task["cm"] = 1          # by hand: DefsCit.COMMONS_PCT of the building's rate (Colony._work)
	return true

## One meal (Colony._tick_food, citizens on): the next colonist in ascending id eats through the ledger
## (take_meal: own claims, else rations by law). Children eat every second turn. A loaf or a cut feeds its eater
## MEAL_VALUE meals.
func eat() -> void:
	var n: int = c.agents.size()
	if n == 0:
		return
	var a = null
	for _k in 2 * n:
		a = _next_after(eat_id)
		eat_id = int(a.id)
		if int(a.get("ls", 0)) == Families.CHILD:
			a["eh"] = 1 - int(a.get("eh", 0))
			if int(a["eh"]) == 1:
				continue
		break
	_fields(a)
	if int(a.mc) > 0:
		a.mc = int(a.mc) - 1
		_fed(a)
		return
	var r: int = cit.take_meal(int(a.id))
	if r >= 0:
		c.stock[r] -= 1
		a.mc = int(Defs.MEAL_VALUE[r]) - 1
		_fed(a)
		return
	a.hun = mini(int(a.hun) + 1, 10)
	c.hunger = mini(c.hunger + 1, n * 10)

func _fed(a: Dictionary) -> void:
	a.hun = maxi(0, int(a.hun) - 1)
	c.hunger = maxi(0, c.hunger - 1)

func _next_after(id: int) -> Dictionary:
	for a in c.agents:
		if int(a.id) > id:
			return a
	return c.agents[0]

# --- Host interface (CITIZENS_CONTRACT section 3) ---------------------------------------------------------------

func cit_day_time() -> int:
	return int(sim.day_time)

func cit_day() -> int:
	return int(sim.day)

func cit_stage() -> int:
	return 1

func cit_center() -> Vector2i:
	return c.home

## Lane cit-idle r2: free storage for good r (Colony.room_for: food room counted apart).
func cit_room(r: int) -> int:
	return c.room_for(r)

func cit_radius() -> int:
	return Defs.COLONY_RADIUS

func cit_stock(r: int) -> int:
	return int(c.stock[r])

## colony.agent(aid) with a remembered index (lane v021-citperf: the snapshot and the work credit look up every
## member; colony.agent scans the whole list). The index is checked on every use and a miss rescans, so the answer is
## always colony.agent's (ids are unique).
func _agent(aid: int) -> Variant:            # Variant: an untyped return is inferred as null in-class (subscripts then fail to parse)
	var ags: Array = c.agents
	var i: int = int(_aidx.get(aid, -1))
	if i >= 0 and i < ags.size() and ags[i].id == aid:
		return ags[i]
	if _apass == 1:                 # the walk's first miss: remember everybody once
		_apass = 2
		_aidx.clear()
		for j in ags.size():
			_aidx[int(ags[j].id)] = j
		i = int(_aidx.get(aid, -1))
		return ags[i] if i >= 0 else null
	if _apass == 2:
		return null                 # a soldier or a courier: away, not in c.agents
	for j in ags.size():
		if ags[j].id == aid:
			_aidx[aid] = j
			return ags[j]
	return null

## births-fix: around a walk over all households in which nobody is born, dies, leaves or comes back (weddings,
## home growth). Soldiers and couriers stay members of their family, and each question about one searched the whole list.
func cit_pass(on: bool) -> void:
	_apass = 1 if on else 0
	_away_par = null

## Lane births (weddings.gd): what the daily wedding walk reads, without a record per person or building.
func cit_ls(aid: int) -> int:
	var a = _agent(aid)
	return int(a.get("ls", 0)) if a != null else -1

## Lane births: the first household from list[i] on whose first person is a grown-up under 84 (list.size() = none). One
## call for the whole search: a big town has hundreds of old people who live alone.
func cit_next_able(mem: Array, list: PackedInt32Array, i: int) -> int:
	var ags: Array = c.agents
	var n: int = ags.size()
	while i < list.size():
		var aid: int = mem[list[i]][0]
		var j: int = _aidx.get(aid, -1)
		var a = ags[j] if j >= 0 and j < n and ags[j].id == aid else _agent(aid)
		if a != null and int(a.get("ls", 0)) == 0:
			break
		i += 1
	return i

## Lane births: the first household from list[i] on with three or more grown-ups (list.size() = none), in one call.
## Children come last in a household, so most are answered after a few of them.
func cit_next_grown(mem: Array, list: PackedInt32Array, i: int) -> int:
	var ags: Array = c.agents
	var n: int = ags.size()
	while i < list.size():
		var m: PackedInt32Array = mem[list[i]]
		var left: int = m.size()             # people who may be grown-ups
		var k: int = left - 1
		while k >= 0 and left >= 3:
			var j: int = _aidx.get(m[k], -1)
			var a = ags[j] if j >= 0 and j < n and ags[j].id == m[k] else _agent(m[k])
			if a != null and int(a.get("ls", 0)) == 1:
				left -= 1
			elif k < 3:
				break                        # (a grown-up this far down: _grown_child has the last word)
			k -= 1
		if left >= 3:
			break
		i += 1
	return i

func cit_born(aid: int) -> int:
	var a = _agent(aid)
	return int(a.get("born", 0)) if a != null else 0

## births-fix: a person's two parents in one number (citizens._set_parents), 0 = unknown: came from outside, or an old
## save. It is in the colonist's own record, so it is saved and hashed with it, and goes along when he is away.
func cit_par(aid: int) -> int:
	var a = _agent(aid)
	if a != null:
		return int(a.get("par", 0))
	if _apass == 0 or _away_par == null:
		_away_par = _read_away()
	return int(_away_par.get(aid, 0))

func cit_set_par(aid: int, n: int) -> void:
	var a = _agent(aid)
	if a != null:
		a["par"] = n

## {id: parents} of the soldiers, gun crews and couriers who have some.
func _read_away() -> Dictionary:
	var out := {}
	if c.mil != null:
		for u in c.mil.sol:
			var r: Array = c.mil.sol[u]
			_note_par(out, r[c.mil.R_AGENT])
			for a in c.mil._crew_of(r):
				_note_par(out, a)
	if sim != null and sim.letters != null:
		for k in sim.letters.couriers:
			_note_par(out, k.agent)
	return out

static func _note_par(out: Dictionary, a: Dictionary) -> void:
	if int(a.get("par", 0)) != 0:
		out[int(a.id)] = int(a.par)

## Beds of a finished building at its level (0 = none, or still a site).
func cit_home_beds(bid: int) -> int:
	var b = c.building(bid) if bid > 0 else null
	return int(Levels.row(b).get("beds", 0)) if b != null and b.done else 0

## [beds in all finished public buildings, [[id, beds] ...] of the public homes among them, lowest id first].
## Cross-fix a2: a company's or the state economy's home is not public, no family is given it. Its beds still count:
## people without a home sleep in them.
func cit_public_homes() -> Array:
	var beds := 0
	var out: Array = []
	var up := true                           # ids ascending already (they nearly always are)
	var last := 0
	for b in c.buildings:
		if b.get("own", 0) == 0 and b.done:
			var n: int = int(Levels.row(b).get("beds", 0))
			if n > 0:
				beds += n
				if DC.is_home(b.kind) and not b.has("eo"):   # cross-fix a2
					out.append([int(b.id), n])
					up = up and int(b.id) > last
					last = int(b.id)
	if not up:
		out.sort_custom(func(x, y): return x[0] < y[0])
	return [beds, out]

func cit_bed_balance() -> int:
	return _bed_balance()

func cit_agent_ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for a in c.agents:
		out.append(int(a.id))
	return out

func cit_agent(aid: int) -> Dictionary:
	var a = _agent(aid)
	if a == null:
		return {}
	return {"id": aid, "hh": int(a.get("hh", 0)), "gov": int(a.get("gov", 0)), "ls": int(a.get("ls", 0)),
		"b": int(a.b), "sh": int(a.sh), "job": int(a.get("job", 0)), "jt": int(a.get("jt", 0)),
		"x": int(a.x) / Defs.SUB, "y": int(a.y) / Defs.SUB, "hunger": int(a.get("hun", 0)),
		"born": int(a.get("born", 0))}   # lane v021-hooks (J3a hook 3): school age (schools._enrol_child)

func cit_building_ids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for b in c.buildings:
		out.append(int(b.id))
	return out

func cit_building(bid: int) -> Dictionary:
	var b = c.building(bid)
	if b == null:
		return {}
	var d: Dictionary = Levels.row(b)   # LV-B2: beds / workers at its level (a levelled building is always done)
	var cost: Array = Levels.cost_of(b)   # its own price (a bridge's span, an outpost paid in logs)
	var need_res: Array = []
	need_res.resize(Defs.RES_COUNT)
	need_res.fill(0)
	var need := 0
	var left := 0
	if not b.done:
		for r in mini(cost.size(), Defs.RES_COUNT):
			var m: int = maxi(0, int(cost[r]) - int(b.delivered[r]))
			need_res[r] = m
			need += m
		left = maxi(0, (int(d.build) * 100 - int(b.progress) + 99) / 100)
	return {"id": bid, "kind": b.kind, "x": int(b.x), "y": int(b.y), "own": int(b.get("own", 0)), "done": bool(b.done),
		"need": need, "need_res": need_res, "left": left, "beds": int(d.get("beds", 0)), "workers": int(b.workers),
		"cap": int(d.get("cap", 0)), "lv": Levels.lv(b), "up": int(b.get("up", 0))}

## Lane store-sells: what the open public sites and level ups still need of good r (counted once a tick, _site_need).
## Lane store-fix: those nobody can walk to just now count too (they are tried again after Defs.UNREACH_RETRY_TICKS).
func cit_public_need(r: int) -> int:
	return _site_need(0, r) + int(_need_far.get(r, 0))

## The same number for words (Citizens.store_keeps): counted here and now, no once-a-tick answer read or written.
func cit_public_need_now(r: int) -> int:
	var need := {}
	var far_need := {}
	_count_need(need, {}, far_need, {})
	return int(need.get(r, 0)) + int(far_need.get(r, 0))

## Lane first-hour: units of good r on the way to site bid (citizens.site_lacks: the view, and the store's sale).
## Lane store-fix: a family's site: a load somebody is only walking to storage for still lies in the family's claim
## (Colony._pickup takes it out), so it is not on the way yet: the caller counts it as held. The family's own people
## fetch (may_site) and whoever the player ordered to build there (orders.gd _build).
func cit_incoming(bid: int, r: int) -> int:
	var b = c.building(bid)
	if b == null:
		return 0
	var n: int = int(b.incoming[r])
	var own: int = int(b.get("own", 0))
	if n <= 0 or own <= 0 or c.cit == null or not c.cit.hh.is_alive(own):
		return n
	for aid in c.cit.hh.members[own]:
		n -= _still_held(_agent(aid), bid, r)
	if c.orders != null:
		for aid in c.orders.by_agent:         # a sum: the order they come in does not matter
			var o: Dictionary = c.orders.by_agent[aid]
			if String(o.k) == "build" and int(o.b) == bid:
				var w = _agent(int(aid))
				if w != null and int(w.get("hh", 0)) != own:
					n -= _still_held(w, bid, r)
	return maxi(0, n)

## Units of good r that colonist `a` is on the way to storage for, to bring them to site bid.
static func _still_held(a, bid: int, r: int) -> int:
	if a == null or a.task.is_empty():
		return 0
	var t: Dictionary = a.task
	if String(t.k) != "haul" or String(t.s) != "src" or int(t.from) != 0 or int(t.to) != bid or int(t.r) != r or t.has("up"):
		return 0
	return int(t.n)

## v0.2.4 LV-CIT (building-levels 4.3, the upgrade trigger before the charter): LevelsGrowth.desirability of a building
## ({score, need, block, parts}; {} = no such building). Read at a household review only, never per tick.
func cit_desirability(bid: int) -> Dictionary:
	var b = c.building(bid)
	return {} if b == null else LevelsGrowth.desirability(c, b)

## Household `hid` starts building `bid`'s step one level up, paid from its claims (Levels.apply_upgrade with by = hid;
## its goods are hauled from the claims, avail_for). "" = started, else the reason.
func cit_upgrade(bid: int, hid: int, tick: int) -> String:
	var b = c.building(bid)
	if b == null:
		return "no such building"
	return Levels.apply_upgrade(c, {"type": "upgrade", "tick": tick, "id": bid, "to": Levels.lv(b) + 1, "by": hid})

## Households' upgrades under way (up_by > 0) for the colony-wide cap.
func cit_upgrades_running() -> int:
	var n := 0
	for id in c._upg:
		var b = c.building(int(id))
		if b != null and int(b.get("up_by", 0)) > 0:
			n += 1
	return n

## The town has as many people as it can have (babies on the way count): the births' own rule (Families._town_stop).
func cit_at_cap() -> bool:
	return bool(c.families.at_cap(c.population()))

## Lane births (home_growth.gd). The level of home `bid` when it is h's own, finished, not growing and full with n
## people, else -1.
func cit_full_home(bid: int, h: int, n: int) -> int:
	var b = c.building(bid)
	if b == null or not b.done or int(b.get("own", 0)) != h or b.has("up") or n < int(Levels.row(b).get("beds", 0)):
		return -1
	return Levels.lv(b)

## [money the working classes hold above the days of needs they keep back, the colonists it belongs to].
func cit_savings() -> Array:
	var e = c.econ
	if e == null or not e.chartered():
		return [0, 0]
	var sum := 0
	var heads := 0
	for v in _surplus(e):
		sum += int(v)
	for k in DE.WORK_CLS:
		heads += int(e.households.pop(k))
	return [sum, heads / DE.BED_SCALE]

static func _surplus(e) -> Array:
	var keep: int = DE.needs_cost(e.market.prices, 2) * DE.BUFFER_DAYS
	var out: Array = []
	for k in DE.WORK_CLS:
		out.append(maxi(0, int(e.ledger.bal(DE.ACC_HH + k)) - keep * int(e.households.pop(k))))
	return out

## The steps up a family's home can take today, and what the store can spare for them:
## [{level now: [price at the town's store, [[good, n] ...]]}, {good: n}]. Spare = the public store past what open public
## sites and level ups still wait for, what company sites still wait for and the state office could sell them, what counts
## of the state's reserve (_state_keep: the player's in full, the charter's as at most one building's worth) and
## OWN_USE_DAYS of what the town's own workshops use.
const OWN_USE_DAYS := 2

func cit_growth_offer() -> Array:
	var e = c.econ
	var steps := {}
	var spare := {}
	if e == null or not e.chartered():
		return [steps, spare]
	for at in Levels.max_level("shelter"):
		var to: int = at + 1
		var kind: String = Levels.place_as("shelter", at)[0]
		var fk: String = Levels.place_as("shelter", to)[0]
		if Levels.level_unlocked(c, kind, to) != "" or (fk != kind and not c.tech.kind_unlocked(fk)):
			continue
		var goods: Array = []
		var price := 0
		var step: Array = Levels.step_cost(kind, to)
		for r in step.size():
			var n: int = int(step[r])
			if n <= 0:
				continue
			if not spare.has(r):
				spare[r] = int(cit.held(0, r)) - _site_need(0, r) - _state_keep(r)
			var g: int = DE.good_of_res(r)
			if g < 0 or int(spare[r]) < n:
				goods = []
				break
			goods.append([r, n])
			price += n * int(e.market.price(g))
		if not goods.is_empty():
			steps[at] = [price, goods]
	if steps.is_empty():
		return [steps, spare]
	_less_company_sites(e, spare)
	_less_own_use(spare)
	for at in steps.keys():
		for g in steps[at][1]:
			if int(spare[g[0]]) < int(g[1]):
				steps.erase(at)
				break
	return [steps, spare]

## Lane home-planks: companies buy on the market only, and of the public store the office sells just what lies above its own
## number (Government.office_above). Before, all they waited for was held back, 1,300 to 4,500 planks beside a store of 250.
func _less_company_sites(e, spare: Dictionary) -> void:
	var waits := {}
	for p in e.construction.projects:
		if String(p.state) != "queued" and String(p.state) != "active":
			continue
		for m in p.mats:
			var r: int = DE.res_of(int(m[0]))
			if spare.has(r):
				waits[r] = int(waits.get(r, 0)) + maxi(0, int(m[1]) - int(m[2]))
	for r in waits:                                  # (each good by itself: the order changes nothing)
		spare[r] = int(spare[r]) - mini(int(waits[r]), int(e.gov.office_above(e, c, r)))

func _less_own_use(spare: Dictionary) -> void:
	for b in c.buildings:
		if int(b.workers) <= 0 or not b.done or int(b.get("own", 0)) != 0:
			continue
		var ins: Array = Automation.inputs(b)
		if ins.is_empty() or firm_rests(b):
			continue
		var d: Dictionary = Levels.row(b)
		var rc: Dictionary = d.get("recipe", d.get("craft", {}))
		for row in ins + Array(rc.get("opt", [])):
			var r: int = int(row[0])
			if spare.has(r):
				spare[r] = int(spare[r]) - OWN_USE_DAYS * int(b.workers) * int(row[1]) * Levels.batch_of(d) \
					* DC.DAY_WORK_TICKS * Levels.speed_of(d) / (100 * maxi(1, int(rc.get("ticks", 1))))

## Household hid starts home bid's step up and pays `price` into the treasury, each working class by what it has over.
## "" = started and paid, else why not (nothing changed).
func cit_grow_home(bid: int, hid: int, price: int, tick: int) -> String:
	var e = c.econ
	var over: Array = _surplus(e)
	var sum := 0
	for v in over:
		sum += int(v)
	if price <= 0 or sum < price:
		return "they can't pay for it"
	var why: String = cit_upgrade(bid, hid, tick)
	if why != "":
		return why
	var left := price
	for k in over.size():
		left -= int(e.ledger.pay_upto(DE.ACC_HH + k, DE.ACC_GOV, price * int(over[k]) / sum, DE.Tag.STATE_SALE, DE.Cause.POP_GROWTH))
	for k in over.size():       # the few mills the shares round off
		var had: int = int(over[k]) - price * int(over[k]) / sum
		left -= int(e.ledger.pay_upto(DE.ACC_HH + k, DE.ACC_GOV, mini(left, had), DE.Tag.STATE_SALE, DE.Cause.POP_GROWTH))
	return ""

## cit_building's kind, x, y, done (and a grown one's "lv") only (lane cit-perf-2: the land value sweep and the planner's collect read no
## more; no cost / need arrays built). {} = no such building.
func cit_building_pos(bid: int) -> Dictionary:
	var b = c.building(bid)
	if b == null:
		return {}
	if b.has("lv"):
		return {"kind": b.kind, "x": int(b.x), "y": int(b.y), "done": bool(b.done), "lv": int(b.lv)}
	return {"kind": b.kind, "x": int(b.x), "y": int(b.y), "done": bool(b.done)}

## The room of finished store `bid`: its level's own and Big storage, the same answer as the colony's capacity.
func cit_store_room(bid: int) -> int:
	var b = c.building(bid)
	return 0 if b == null else int(c.capacity_of(b))

func cit_terrain(x: int, y: int) -> int:
	return int(c.world.tile(posmod(x, Defs.WORLD_W), y))

## Lane v021-qol2: a granted stump petition: an open "stumps" work area (high priority; free crew dig it) from (x, y)
## to (x2, y2), corners inclusive. An open stumps area already at that corner is the promise again. Returns the area
## id, 0 when no stump is left there to dig (or no orders).
func cit_dig_area(x: int, y: int, x2: int, y2: int) -> int:
	var o = c.orders
	if o == null:
		return 0
	var xm := posmod(x, Defs.WORLD_W)
	for id in o.areas:
		var ar: Dictionary = o.areas[id]
		if str(ar.kind) == "stumps" and int(ar.open) == 1 and int(ar.x) == xm and int(ar.y) == y:
			return int(id)
	var n: int = o.next_area
	o._area(c, [], x, y, x2, y2, "stumps", true, 2)
	if not o.areas.has(n):
		return 0
	o.version += 1
	return n

func cit_road(x: int, y: int) -> int:
	return 2 if c.roads.has(Defs.tkey(x, y)) else 0

## The best of cit_road over a land value cell's middle row (y0 + half - 1) and middle column (x0 + half - 1), i over
## 0 .. DC.VALUE_CELL - 1 (land.gd _refresh_cell; lane cit-perf-2: one call, not 16). Roads here are 2 or 0, so
## the first road found answers.
func cit_road_cross(x0: int, y0: int, half: int) -> int:
	var roads: Dictionary = c.roads
	var ry := y0 + half - 1
	var cx := x0 + half - 1
	for i in DC.VALUE_CELL:
		if roads.has(ry * Defs.WORLD_W + posmod(x0 + i, Defs.WORLD_W)) \
				or roads.has((y0 + i) * Defs.WORLD_W + posmod(cx, Defs.WORLD_W)):
			return 2
	return 0

func cit_blocked(x: int, y: int) -> int:
	return int(c.world.blocked.get(Defs.tkey(x, y), 0))

## cit_terrain, cit_blocked and cit_road of one tile in one call (planner._check; lane cit-perf-3: 1 host call per tile,
## not 3): cit_terrain * 4096 + 2 * cit_road + (1 if cit_blocked != 0 else 0). Same reads as the three calls.
func cit_tile3(x: int, y: int) -> int:
	var wx := posmod(x, Defs.WORLD_W)
	var k := y * Defs.WORLD_W + wx
	var v := int(c.world.tile(wx, y)) * 4096
	if int(c.world.blocked.get(k, 0)) != 0:
		v += 1
	if c.roads.has(k):
		v += 4
	return v

func cit_placement_error(kind: String, x: int, y: int) -> String:
	if not probe_on:
		var e: String = sim.placement_error(kind, posmod(x, Defs.WORLD_W), y)
		_note_ok(e, kind, x, y)
		return e
	var xm := posmod(x, Defs.WORLD_W)
	var sz: Vector2i = Defs.bdef(kind).size
	var q := [int(prof_clock.call())]
	c._enclosed(xm, y, sz)
	q.append(int(prof_clock.call()))
	c._cut_off(xm, y, sz)
	q.append(int(prof_clock.call()))
	if Defs.bdef(kind).has("gather"):
		c.gather_tiles(kind, xm, y)
	q.append(int(prof_clock.call()))
	if kind == "farm":
		c._pick_field({"x": xm, "y": y, "w": sz.x, "h": sz.y, "kind": kind})
	q.append(int(prof_clock.call()))
	c.placement_error(kind, xm, y)
	q.append(int(prof_clock.call()))
	var err: String = sim.placement_error(kind, xm, y)
	q.append(int(prof_clock.call()))
	for k in 5:
		prof[9 + k] += int(q[k + 1]) - int(q[k])
	prof[8] += int(q[6]) - int(q[5])
	_note_ok(err, kind, x, y)
	return err

## Lane cit-perf (planner CONFIRM): fills the colony's placement memos for a candidate, one part a tick before its
## full check (Colony.placement_error then reads them: same answers, the floods on separate ticks). Part 0 _cut_off,
## 1 _enclosed, 2 gather_tiles' reach (gatherers only). false = nothing to do for this kind (decided by kind and part
## only, never by what the memos hold, so the planner's schedule does not depend on cache state).
func cit_warm(kind: String, x: int, y: int, part: int) -> bool:
	if not Defs.has_kind(kind):
		return false
	var d: Dictionary = Defs.bdef(kind)
	var sz: Vector2i = d.size
	var xm := posmod(x, Defs.WORLD_W)
	match part:
		0:
			c._cut_off(xm, y, sz)
			return true
		1:
			c._enclosed(xm, y, sz)
			return true
		2:
			if d.has("gather"):
				c.gather_tiles(kind, xm, y)
				return true
	return false

## Lane cit-perf: the planner places the site its full check just passed in the same tick (citizens._poll_siting runs
## right after planner.step, nothing moves in between). Sim.placement_error is colony.placement_error plus the hero
## rules, so place()'s own colony.placement_error would say "" again: cit_place skips it (0.1-0.25 ms, or the whole
## check when its memos were cold) when kind, spot, tick and the buildings standing (world_mark) all still match.
func _note_ok(err: String, kind: String, x: int, y: int) -> void:
	_ok_at = [kind, posmod(x, Defs.WORLD_W), y, int(c.tick), int(c.world_mark()), int(c.world.pass_ver)] if err == "" else []

func _still_ok(kind: String, x: int, y: int) -> bool:
	return _ok_at.size() == 6 and _ok_at[0] == kind and int(_ok_at[1]) == x and int(_ok_at[2]) == y \
		and int(_ok_at[3]) == int(c.tick) and int(_ok_at[4]) == int(c.world_mark()) and int(_ok_at[5]) == int(c.world.pass_ver)

func cit_depots() -> PackedInt32Array:
	var out := PackedInt32Array()
	for b in c.buildings:
		if b.done and DC.DEPOT_KINDS.has(b.kind):
			out.append(int(b.id))
	return out

## Jobs land on the colony's own fields: BUILDING = a.b (the worker logic runs it), COMMONS / CREW = think() above,
## SITE and NONE = idle (the permission filter keeps a family on its own sites). Children are refused.
func cit_set_job(aid: int, job: int, target: int) -> void:
	var a = _agent(aid)
	if a == null:
		return
	if int(a.get("ls", 0)) == Families.CHILD:
		# lane v021-hooks (J3a hook 4): a child seated at a school (schools.gd, jobs on) walks there through the day
		# (Colony._think -> _study); no building job, a.b stays 0. Any other job is refused as before.
		if job == DC.Job.STUDY or job == DC.Job.NONE:
			_fields(a)
			a.job = job
			a.jt = target if job == DC.Job.STUDY else 0
		return
	_fields(a)
	if job == DC.Job.NONE or job == DC.Job.CREW:
		target = 0
	var want_b: int = target if (job == DC.Job.BUILDING or job == DC.Job.HIRED) else 0   # v0.2.1: a hire works there too
	if want_b != 0:
		var nb = c.building(want_b)
		if nb == null or not nb.done:
			want_b = 0
	a.job = job
	a.jt = target
	if int(a.b) == want_b:
		return
	if job == DC.Job.CREW:
		var cb = c.building(int(a.b))
		if cb != null and int(cb.get("own", 0)) == 0:
			return                 # crew keep a public job they were given (set_workers)
	var keep_shelter: bool = String(a.task.get("k", "")) == "shelter"
	if not keep_shelter:
		c._release(a)
	if int(a.b) != 0:
		var ob = c.building(int(a.b))
		if ob != null:
			ob.workers -= 1
			if int(a.get("gov", 0)) == 1 and job != DC.Job.CREW:
				_post_left(ob)         # a crew member leaves the crew and its public job: the post stays open
	a.b = want_b
	if want_b != 0:
		c.building(want_b).workers += 1

## Lane cit-crew2: Owen's + / - on a public building (the cit_staff command); "" = done, else why not.
func cit_set_staff(bid: int, n: int) -> String:
	return staff(bid, n)

func cit_set_gov(aid: int, on: bool) -> void:
	var a = _agent(aid)
	if a == null:
		return
	a["gov"] = 1 if on else 0
	if not on:
		pins.erase(aid)            # lane crew-work: off the crew (fired or left), off their post
	if not on and int(a.b) != 0:
		var b = c.building(int(a.b))
		if b != null and int(b.get("own", 0)) == 0 and int(a.get("job", 0)) != DC.Job.BUILDING:
			c._release(a)          # leaves a public job the crew held
			b.workers -= 1
			a.b = 0
			_post_left(b)

func cit_set_home(aid: int, bid: int) -> void:
	var a = _agent(aid)
	if a != null:
		c.move_bed(a, bid)          # lane kept-fix: the tick's bed count follows
	if cit.chartered:               # births-fix: a baby on the way moves with its parent (weddings, a free or bought home)
		c.families.moved(aid, bid)

func cit_set_hh(aid: int, hid: int) -> void:
	var a = _agent(aid)
	if a != null:
		_fields(a)
		a["hh"] = hid

func cit_place(kind: String, x: int, y: int, owner: int) -> int:
	var t0 := int(prof_clock.call()) if prof_on else 0
	var xm := posmod(x, Defs.WORLD_W)
	var bid := 0
	if _still_ok(kind, xm, y):
		bid = c.place_checked(kind, xm, y)        # = place_for without its second placement_error (same answer: "")
		if bid > 0 and owner != 0:
			c.building(bid)["own"] = owner
	else:
		bid = c.place_for(kind, xm, y, owner)
	_ok_at = []
	if prof_on:
		prof[2] += int(prof_clock.call()) - t0
	return bid

func cit_set_owner(bid: int, owner: int) -> void:
	var b = c.building(bid)
	if b != null:
		b["own"] = owner
		if cit.chartered and int(b.get("up_by", 0)) > 0:
			b["up_by"] = owner   # births-fix: the bigger home goes on for the heir, or as public work (the normal cancel)

## Lane store-fix: household hid ended. What its people carry, and what they are still out to fetch for it, is its
## heir's (0 = the town's); else the number of a family that is no more took the load, and nobody was credited.
func cit_heir(hid: int, heir: int) -> void:
	for a in c.agents:
		var co: int = int(a.get("co", 0))
		if co == hid:
			a["co"] = heir
		elif co < 0:
			a["co"] = _bounty_heir(co, hid, heir)
		if a.task.has("co") and int(a.task.co) == hid:
			a.task["co"] = heir
		elif int(a.task.get("co", 0)) < 0:
			a.task["co"] = _bounty_heir(int(a.task.co), hid, heir)

## Lane estate-fix: a bounty's load names the family it is paid to (gov.bounty_delivered). Family hid's become heir's; with
## heir 0 the load still counts for the bounty and nobody is paid, so newcomers with the number are not either.
static func _bounty_heir(co: int, hid: int, heir: int) -> int:
	return co - heir + hid if (-co) % DC.BOUNTY_CO == hid else co

func cit_news(text: String) -> void:
	c._event(text)
