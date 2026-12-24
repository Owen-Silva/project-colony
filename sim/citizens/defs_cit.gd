extends RefCounted
## Self-running citizens: every constant of sim/citizens in one place (CITIZENS_CONTRACT.md). Integer only.
## Numbers follow research/self-running-citizens.md sections 1.3-1.7 and 5; tunables are marked.

const Defs = preload("res://sim/defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")

const BP := 10000
const RES := Defs.RES_COUNT
## v0.2.4 LV-B: the goods the families' market day clears (one good per tick per pass, barter.step). The five level
## goods (bricks .. space alloy) wait for lane LV-C, so a market day takes exactly as many ticks as in v0.2.3.
const MARKET_RES := Defs.RES_COUNT_V023

## v0.2.4 LV-B: a flat rows * RES save array written before the level goods (rows * 22) moved onto the 27 stride, each
## row padded with zeros for the new goods. Lane left-fix: and one from v0.1.x or v0.2.0 (rows * 15), which kept its
## place before, so each family's goods went to other families. Arrays of any other size come back unchanged.
const RES_OLD := [15, Defs.RES_COUNT_V023]
static func restride(a: Array, rows: int) -> Array:
	for old: int in RES_OLD:
		if rows <= 0 or RES == old or a.size() != rows * old:
			continue
		var out: Array = []
		out.resize(rows * RES)
		out.fill(0)
		for i in rows:
			for r in old:
				out[i * RES + r] = a[i * old + r]
		return out
	return a

# --- Needs (plan 1.3) ---------------------------------------------------------------------------------------
enum Tier { FOOD, SHELTER, WARMTH, TOOLS, COMFORT, WANTS }
const TIERS := 6
const TIER_NAMES := ["food", "shelter", "warmth", "tools", "comfort", "wants"]
## need_mult_bp(k) = BP + MULT_BP[k] * (BP - sat[k]) / BP. Food is steep (x30 when starving) so food work beats
## gathering for a home until about half of a household's 2 days are covered (the starvation guard). Tunable.
const MULT_BP := [290000, 20000, 10000, 5000, 5000, 3000]
## Value of a fully met tier per person per game day (vp): drives the gain of a home / warmth / comfort project.
const NEED_VP_DAY := [0, 150, 100, 80, 60, 40]
## Lane cit-grow: the value a day of the bed a full family's next child needs = one more person with every tier met
## (the sum of NEED_VP_DAY, 430). Valued only as SHELTER (150) a shelter-to-house step scored (150 + comfort 60) x
## PAYBACK_DAYS = 1260 < the house's 2400, so a full home never grew; at 430 it is (430 + 60) x 6 = 2940 > 2400,
## while a stone house ((430 + 90) x 6 = 3120 < 7100) still waits for a bigger reason.
const WANTED_BED_VP_DAY: int = NEED_VP_DAY[Tier.FOOD] + NEED_VP_DAY[Tier.SHELTER] + NEED_VP_DAY[Tier.WARMTH] \
	+ NEED_VP_DAY[Tier.TOOLS] + NEED_VP_DAY[Tier.COMFORT] + NEED_VP_DAY[Tier.WANTS]
## Value points per unit at base (== Trade.CENTS, so caravans and the market day agree; a test pins it).
const BASE_VP := [20, 20, 20, 50, 15, 30, 60, 40, 100, 40, 60, 40, 50, 150, 300,
	40, 120, 60, 90, 80, 160, 600,   # v0.2.1 L3: saltpeter, steel, oil, fuel, gunpowder, explosive, engine
	45, 55, 110, 500, 700]           # v0.2.4 LV-B: bricks, concrete, glass, electronics, space alloy
## The tier a good serves (-1 = none: trade value only). Building materials serve shelter (through projects).
const GOOD_TIER := [Tier.SHELTER, Tier.SHELTER, Tier.FOOD, Tier.SHELTER, -1, -1, Tier.FOOD, -1, Tier.COMFORT,
	Tier.FOOD, Tier.SHELTER, -1, -1, -1, Tier.TOOLS,
	-1, -1, -1, -1, -1, -1, -1,   # v0.2.1 L3 goods: trade value only
	Tier.SHELTER, Tier.SHELTER, Tier.SHELTER, -1, -1]   # v0.2.4 LV-B: brick, concrete, glass build homes; the rest trade only
const SURPLUS_BP := 3000            # a good held beyond its keep target is worth 30 % (what it fetches at market)
## TUNING (cit0): a spare good (no need, no project lacks it) is worth SURPLUS_BP only until the family holds this
## many (about what one market day takes off its hands); beyond it nothing, so idle hands rest instead of filling the
## colony's depots (full depots pause ALL output in the stub, food included). Food's keep is FOOD_DAYS_FULL days held.
## And only while the good was short at the last market day (nobody pays for what nobody wants): choices._value_of.
const SURPLUS_KEEP := 20
const PROJECT_BONUS_BP := 20000     # goods the open project still lacks: x2
const SHORT_CAP_BP := 20000         # shortage-list signal caps at x2
const FOOD_DAYS_FULL := 2           # tier 1 full at 2 game days of meals (held + expected own output)
const MEALS_PER_DAY := Defs.DAY_TICKS / Defs.EAT_INTERVAL     # 5 meals a game day per adult
## Eat weight in half meals: adult and elder 2, child 1 (children eat half).
const EAT_HALF := [2, 1, 2]
const SAT_OWN_HOME := 10000
const SAT_PUBLIC_BED := 6000
const SAT_CAMPFIRE := 2500
const SAT_ROUGH := 0
const WARM_RADIUS := Defs.WARM_RADIUS
const FOOD_FIRST_BP := 5000         # no non-food project while tier 1 is under 50 %
const RESERVE_FOOD_DAYS := 2        # market day: food kept back before offering

# --- Reviews and choices (plan 1.4, 1.7) --------------------------------------------------------------------
const REVIEW_TICKS := 3600          # each household reviews every 2 game minutes (accumulator)
const EVENT_REVIEWS_PER_TICK := 1   # plus at most one queued event review a tick
const REASONS_KEPT := 8             # reason lines kept per household
const LOG_KEPT := 64                # town log lines kept
const SHORT_BP_PER_DAY := 2500      # value signal per market day a good stays short (x1.25, x1.5 ... capped x2)
const SWITCH_BP := 1500             # a person changes job only for >= 15 % more value
const PAYBACK_DAYS := 6
const COMMONS_PCT := 60             # gathering by hand = 60 % of the building's rate
const DAY_WORK_TICKS := Defs.NIGHT_START   # working ticks in a game day (12600)
## The work-day unit (lane v021-hooks): WORK_DAY worked ticks = one design day of skill growth (skills.gain / days)
## and of school attendance (schools.gd). The colony host counts a worked tick only while hands are on the job
## (Colony._work -> host_colony.work_jobs; walking, hauling and meals are not work). Measured over one whole game day
## (test_citizens_jobs_host test_jobs_host_work_day_unit, CITWORKDAY seed 22): working adults logged 2841-4630 such
## ticks, median 3625, about 1/4 of DAY_WORK_TICKS. (Lane v021-jobsbal probe 4's 540-770 was one household review,
## REVIEW_TICKS 3600: jobs.credit takes the counter at every review, five a day.) So WORK_DAY = DAY_WORK_TICKS /
## WORK_DAY_DIV = 3150, and every other worked-tick source is put on the same scale: a school sit
## (host_colony.STUDY_SIT = 60 ticks there) counts STUDY_SIT / WORK_DAY_DIV = 15, so a student sitting the whole
## working day counts 3150; a host without cit_take_worked (the test stub) counts elapsed ticks x WORK_DAY /
## Defs.DAY_TICKS (a whole game day = 3150). A full-time worker or student = about one day per game day.
const WORK_DAY_DIV := 4
const WORK_DAY := DAY_WORK_TICKS / WORK_DAY_DIV   # 3150
const ELDER_WORK_PCT := LC.ELDER_WORK_PCT
const PROJECTS_DIV := 3             # at most ceil(households / 3) private projects siting or supplying at once
const SHORT_DAYS_FOR_BUILD := 2     # a good short this many market days running justifies a raw/workshop building
const MAX_BUILDERS := 3             # own adults on one project
## Lane cit-idle r2 (B, full town): the depot a family builds when the town's storage is full for its goods.
const FAMILY_DEPOT := "storage"
const FORAGERS_MAX := 2             # colony-wide: beyond this the bushes run out, so food projects become farms
## Lane cit-herd (coordinated entry; Owen: "every family won't have a farm", 9 families planned a sawmill at once):
## a business (FOOD_KINDS, RAW_KINDS, WORKSHOP_KINDS) opens only for a gap the town's pipeline cannot cover. The
## pipeline is every building of the good's kinds (built, under construction, a site still being chosen), each counted
## at ENTRY_HANDS workers for ENTRY_COVER_DAYS days of output; the gap is the last market day's wanted - offered.
## And never a second of one kind while another family's plan of it is open (siting, supplying or building).
const ENTRY_HANDS := 2
const ENTRY_COVER_DAYS := 2
## Food (lane cit-herd): while food is short SHORT_DAYS_FOR_BUILD market days running, a food business may also open
## while the town's food businesses (ENTRY_HANDS each) make under FOOD_ENTRY_PCT of what the town eats a day.
const FOOD_ENTRY_PCT := 100
## Lane cit-herd (no-player seed 2 probe): a food business keeps FOOD_SELL_DAYS days of its output for sale (the town's
## granary now that families no longer each farm); with one day the town held ~4 meals a head and the births gate
## (10 a head) never opened.
const FOOD_SELL_DAYS := 2
## A household whose tier-1 food is under this does not lift project goods to the project's payback (food first): a
## starving family of 2 fetched logs for its sawmill for 3 game days with no food in hand.
const FLOOR_FOOD_BP := 5000

## v0.2.1 jobs (lane v021-J1): HIRED (target = another family's building bid) and STUDY (target = school bid) are
## APPENDED, never reordered, so old saves' job ints keep their meaning. Only set while citizens.jobs_on.
enum Job { NONE, BUILDING, COMMONS, SITE, CREW, BOUNTY, HIRED, STUDY }
const JOB_NAMES := ["idle", "work", "gather", "build", "crew", "bounty", "hired", "study"]
enum Plan { NONE, SITING, SUPPLYING, BUILDING }
const PLAN_NAMES := ["none", "siting", "supplying", "building"]

# --- Kinds (plan 2.1) ---------------------------------------------------------------------------------------
const HOME_KINDS := ["shelter", "house", "stone_house"]
const HOME_LEVEL := {"shelter": 1, "house": 2, "stone_house": 3}
const HOME_COMFORT_BP := 2500       # comfort per home level (shelter 1, house 2, stone house 3)
const PANTRY := {"shelter": 10, "house": 20, "stone_house": 30}   # depot room a finished home adds (phase 1)
const PRIVATE_KINDS := ["shelter", "house", "stone_house", "farm", "forager", "ranch", "woodcutter", "quarry",
	"sawmill", "mill", "bakery", "weaver", "mason"]
const PUBLIC_KINDS := ["crate", "storage", "warehouse", "campfire", "well", "research_hut", "market_square",
	"town_hall", "coal_generator", "wind_turbine", "power_pole"]
const DUAL_KINDS := ["mine", "smelter", "machine_shop", "shelter", "house"]
const DEPOT_KINDS := ["crate", "storage", "warehouse"]
## Stage a private kind unlocks at (stage 1 = landing; 2 = Settlement).
const KIND_STAGE := {"shelter": 1, "house": 1, "farm": 1, "forager": 1, "woodcutter": 1, "quarry": 1, "sawmill": 1,
	"stone_house": 2, "ranch": 2, "mill": 2, "bakery": 2, "weaver": 2, "mason": 2}
## Expected output per worker per game day [out Res, units, in Res (-1 none), in units]. The stub produces at these
## rates; choices.gd scores with them. Tunable (calibrated to plan 5: a 2-worker farm feeds ~6, an adult chops ~50
## logs a day by hand).
const UNITS_DAY := {
	"farm": [Defs.Res.FOOD, 15, -1, 0],
	"forager": [Defs.Res.FOOD, 18, -1, 0],      # and capped by bushes: 8 food per bush in reach per day
	"woodcutter": [Defs.Res.LOGS, 70, -1, 0],
	"quarry": [Defs.Res.STONE, 40, -1, 0],
	"sawmill": [Defs.Res.PLANKS, 80, Defs.Res.LOGS, 40],
	"mill": [Defs.Res.FLOUR, 60, Defs.Res.WHEAT, 60],
	"bakery": [Defs.Res.BREAD, 50, Defs.Res.FLOUR, 50],
	"weaver": [Defs.Res.CLOTH, 25, Defs.Res.WOOL, 50],
	"mason": [Defs.Res.CUT_STONE, 30, Defs.Res.STONE, 60],
	"ranch": [Defs.Res.WOOL, 12, -1, 0],
}
## Commons (no building): the good and the building whose rate it is 60 % of. Order = option index order.
const COMMONS := [[Defs.Res.FOOD, "forager"], [Defs.Res.LOGS, "woodcutter"], [Defs.Res.STONE, "quarry"]]
## Food kinds a household builds for tier 1, raw kinds for shortages, workshops for short outputs.
const FOOD_KINDS := ["farm", "forager"]
const RAW_KINDS := ["woodcutter", "quarry"]
const WORKSHOP_KINDS := ["sawmill", "mill", "bakery", "weaver", "mason"]
## Every business kind a household opens (lane cit-herd: the pipeline counts, index order = this order).
const BUSINESS_KINDS := ["farm", "forager", "woodcutter", "quarry", "sawmill", "mill", "bakery", "weaver", "mason"]

# --- Jobs (v0.2.1, lane v021-J1; research/jobs-plan.md 3-6). Only read while citizens.jobs_on ---------------
## Skill families (3.1). Index = the slot in skills.gd's packed arrays (aid * SK_COUNT + s); append only.
const SK_FARM := 0
const SK_GATHER := 1
const SK_BUILD := 2
const SK_CRAFT := 3
const SK_LEARN := 4
const SK_HEAL := 5
const SK_COUNT := 6
const SKILL_NAMES := ["Farming", "Gathering", "Building", "Crafting", "Learning", "Healing"]
## Level labels (3.2): Novice 0-24 / Trained 25-49 / Skilled 50-74 / Expert 75-100.
const SKILL_LABELS := ["Novice", "Trained", "Skilled", "Expert"]
const LVL_TRAINED := 25
const LVL_SKILLED := 50
const LVL_EXPERT := 75
## Credentials (bits in skills.cred[aid]).
const CRED_SCHOOL := 1
const CRED_MED := 2
const CRED_SCI := 4
const CRED_ENG := 8
const CRED_DEGREE := 14              # any university degree (MED | SCI | ENG)
const CRED_NAMES := ["School", "Medicine", "Science", "Engineering"]
## Growth (3.3): gain = XP_DAY * (100 - level) / 100 * worked / WORK_DAY, remainder carried.
const XP_DAY := 600
const XP_MAX := 10000                # level = xp / 100
const STUDY_GAIN_PCT := 150          # studying: Learning gain x1.5
const APPRENTICE_PCT := 125          # an Expert co-worker at the same building: +25 %
## Decay (3.4): after SKILL_RUST_DAYS unused, -1 level every SKILL_DECAY_EVERY days; floored at SKILL_FLOOR if the
## skill ever reached SKILL_FLOOR_AT ("you never fully forget").
const SKILL_RUST_DAYS := 6
const SKILL_DECAY_EVERY := 2
const SKILL_FLOOR := 25
const SKILL_FLOOR_AT := 50
## Effects (3.5): output pct = SKILL_PCT_BASE + level / 2 (80 .. 130).
const SKILL_PCT_BASE := 80
## Starting skills (3.6): landing adults get 1-2 skills at 20-40, the rest 0-10; LANDING_SCHOOLED by difficulty
## (Easy, Normal, Hard). Old saves: the current job kind's skill at min(SEED_OLD_BASE + age_days / 2, SEED_OLD_CAP);
## age unknown -> SEED_OLD_FLAT. Current researchers get School; current crew get Building SEED_CREW_BUILD.
const LANDING_SCHOOLED := [3, 2, 1]
const SEED_OLD_BASE := 15
const SEED_OLD_CAP := 45
const SEED_OLD_FLAT := 25
const SEED_CREW_BUILD := 30
## Kind -> skill family (3.1). Unknown kinds -> SK_GATHER so a new building never crashes. Lookup only.
const SKILL_OF_KIND := {
	"farm": SK_FARM, "ranch": SK_FARM, "mill": SK_FARM, "bakery": SK_FARM,
	"forager": SK_GATHER, "woodcutter": SK_GATHER, "quarry": SK_GATHER, "mine": SK_GATHER, "oil_pump": SK_GATHER,
	"sawmill": SK_CRAFT, "weaver": SK_CRAFT, "mason": SK_CRAFT, "smelter": SK_CRAFT, "machine_shop": SK_CRAFT,
	"smithy": SK_CRAFT, "arsenal": SK_CRAFT, "arms_factory": SK_CRAFT, "vehicle_factory": SK_CRAFT,
	"saltpeter_works": SK_CRAFT, "powder_mill": SK_CRAFT, "steel_mill": SK_CRAFT, "refinery": SK_CRAFT,
	"engine_works": SK_CRAFT, "electronics_plant": SK_CRAFT, "alloy_foundry": SK_CRAFT,
	"kiln": SK_CRAFT, "cement_works": SK_CRAFT, "glassworks": SK_CRAFT,   # the town's own (Defs.TOWN_MAKERS)
	"research_hut": SK_LEARN, "school": SK_LEARN, "university": SK_LEARN,
	"clinic": SK_HEAL,
}
## Qualifications (4.1): kind -> [skill, level, cred mask, mode]. mode QM_NONE: open to all; QM_OR: level OR any cred
## bit; QM_AND: level AND any cred bit. Military rows (smithy / arsenal / arms_factory / vehicle_factory) are the
## army-modern kinds in sim/defs.gd; they apply to private and public shops alike (6.4). The skill is only the word the
## screens print: the gate itself reads skill_of_kind (jobs.gd qualifies), so it must be the same one here.
const QM_NONE := 0
const QM_OR := 1
const QM_AND := 2
const QUAL_OF_KIND := {
	"mine": [SK_GATHER, 40, CRED_SCHOOL, QM_OR], "smelter": [SK_CRAFT, 40, CRED_SCHOOL, QM_OR],
	"machine_shop": [SK_CRAFT, 40, CRED_SCHOOL, QM_OR],
	"research_hut": [SK_LEARN, 0, CRED_SCHOOL, QM_AND],
	"school": [SK_LEARN, 40, CRED_SCHOOL, QM_AND],
	"university": [SK_LEARN, 60, CRED_DEGREE, QM_AND],
	"clinic": [SK_HEAL, 25, CRED_SCHOOL, QM_AND],
	"smithy": [SK_CRAFT, 30, CRED_SCHOOL, QM_OR], "arsenal": [SK_CRAFT, 30, CRED_SCHOOL, QM_OR],
	"arms_factory": [SK_CRAFT, 50, CRED_SCHOOL, QM_AND], "vehicle_factory": [SK_CRAFT, 50, CRED_SCHOOL, QM_AND],
}
## One lead-engineer slot per factory needs the Engineering degree; without one the factory runs at LEAD_MISSING_PCT
## (read by the host / army lane). quality_of adds QUALITY_ENG_BONUS when an Engineering-degree holder is on staff.
const LEAD_ENG_KINDS := ["arms_factory", "vehicle_factory"]
const LEAD_MISSING_PCT := 60
const QUALITY_ENG_BONUS := 10
## Hiring (5): going wage starts at CREW_PAY_DEFAULT meals a day; EMA weight 1 / WAGE_EMA_DIV per hire.
const OWNER_MARGIN := 20             # open a slot when the next worker's value >= wage * (100 + 20) / 100
const WAGE_RESERVE_DAYS := 2         # claims must cover 2 days of every hire's wage
const WAGE_STEP_SKILLED := 15        # +15 % when the slot wants Skilled
const WAGE_STEP_EXPERT := 30         # +30 % for Expert or a credential slot
const WAGE_EMA_DIV := 4
const MAX_OFFERS := 4                # openings a worker sees per pass
const JOB_SWITCH_BP := 3000          # an opening must beat the current job by 30 %
const MIN_STAY_DAYS := 2
const HIRE_HOLD_BP := 30000          # lane v021-jobsbal: a held hire in good standing counts 3x its wage (jobs.hold_value)
const APP_LAPSE_DAYS := 1
const SCORE_PER_LEVEL := 4
const SCORE_DAYS_CAP := 20
const SCORE_CRED := 30
## Pay day / firing (5.5, 6.1).
const UNPAID_QUIT_DAYS := 2
const LOSS_DAYS := 2
# A missed day = fewer than NOSHOW_MIN_TICKS ticks worked since the last pay. Lane v021-jobsbal: this was 30 % of
# DAY_WORK_TICKS, but the colony host counts only ticks spent working at the spot (walking and hauling are not work):
# hires at their post logged 540-770 of 12,600 a day (probe 4, seed 12), so every real hire was let go as a no-show
# on its second pay. Turning up and working at all is what a no-show test can judge; output is the owner's notice.
const NOSHOW_MIN_TICKS := 1
const NOSHOW_DAYS := 2
const SICK_DAYS := 3                 # hurt / sick days excused
const PROBATION_DAYS := 2
const BETTER_SCORE := 80
const NOTICE_DAYS := 1
const FIRE_GAP_DAYS := 2             # at most one firing per business per 2 days
const RETRAIN_DAYS := 3
## Herd changes on the jobs path (1.2): a family owns at most MAX_BUSINESSES businesses (open plans count).
const MAX_BUSINESSES := 2
## Kinds counted as businesses besides BUSINESS_KINDS (seam for lane H1, e.g. "housebuilder"). Lookup only.
const BUSINESS_EXTRA := ["housebuilder"]   # lane v021-H1 hook 1: a housebuilder (housing.is_builder) is a business

static func is_business(kind: String) -> bool:
	return BUSINESS_KINDS.has(kind) or BUSINESS_EXTRA.has(kind)

## Lane store-sells: a value (BASE_VP) as the player reads it: "goods worth 25 logs", rounded up and then
## said so: 50 = "goods worth about 3 logs" (lane store-fix).
static func worth_words(v: int) -> String:
	var one: int = BASE_VP[Defs.Res.LOGS]
	return "goods worth %s%s" % ["" if v % one == 0 else "about ", Defs.amount((v + one - 1) / one, Defs.Res.LOGS)]

static func skill_of_kind(kind: String) -> int:
	return int(SKILL_OF_KIND.get(kind, SK_GATHER))

## [skill, level, cred mask, mode]; QM_NONE row for an open kind.
static func qual_of_kind(kind: String) -> Array:
	if QUAL_OF_KIND.has(kind):
		return QUAL_OF_KIND[kind]
	return [skill_of_kind(kind), 0, 0, QM_NONE]

## True when a worker with `level` in the row's skill and credential bits `cred` may be hired for `kind`.
static func qual_ok(kind: String, level: int, cred: int) -> bool:
	var q: Array = qual_of_kind(kind)
	var mode := int(q[3])
	if mode == QM_NONE:
		return true
	var lv_ok := level >= int(q[1])
	var cr_ok := (cred & int(q[2])) != 0
	if mode == QM_OR:
		return lv_ok or cr_ok
	return lv_ok and cr_ok

static func skill_label(level: int) -> String:
	return SKILL_LABELS[clampi(level / 25, 0, 3)]

# --- Government (plan 3) ------------------------------------------------------------------------------------
const LAW_NAMES := ["rations", "levy", "shelter_grant", "work_day", "night_work"]
const RATIONS := ["off", "hungry", "equal"]
const WORK_DAYS := ["short", "normal", "long"]
const WORK_DAY_PCT := [85, 100, 115]
const NIGHT_WORK := ["home", "fires"]
const LAW_DEFAULTS := {"rations": "hungry", "levy": 1500, "shelter_grant": 1, "work_day": "normal", "night_work": "home"}
const LEVY_MAX := 5000
const LEVY_UNPOPULAR := 3000        # approval falls above a 30 % levy
const CREW_PAY_DEFAULT := 5         # meals a day per crew member (paid at sunrise from the public stock)
const CREW_SLOTS_MAX := 50
## Lane cit-bal: an old save switching to citizens (host_colony.adopt) posts this many crew places beyond the people
## already working public buildings, one per open public site at most, so the old town's open sites still get builders.
const ADOPT_CREW_SPARE := 2
## Lane cit-crew: what a family asks, in meals a day, before a member gives up rest or by-hand work for the crew, at
## full comfort (tiers food, shelter, warmth all met); scaled down as those fall short. A comfortable family needs
## more pay; a short one less. A posted meal of pay counts at least at its base value (BASE_VP[FOOD]).
const CREW_ASK_MEALS := 1
const APPROVAL_START := 60
## Lane gov-laws: petitions. A granted petition is a promise: met within PROMISE_DAYS game days or approval falls
## (PROMISE_BROKEN) and the petition reopens. Declined = approval DECLINE_HIT and no new petition from that family
## for DECLINE_QUIET_DAYS days. Granted = approval GRANT_GAIN now; met = the usual +10.
const PROMISE_DAYS := 2
const DECLINE_QUIET_DAYS := 3
## Lane v021-qol2: the stump petition. A family with a home asks for the stumps round it dug out when at least
## PET_STUMPS_MIN stumps stand on its home plot (the home's footprint grown by PET_STUMPS_R tiles each way): a crowded
## plot, not the odd stump; only when it has no other open petition and is not in a refusal's quiet days.
const PET_STUMPS_MIN := 4
const PET_STUMPS_R := 2
const GRANT_GAIN := 5
const DECLINE_HIT := 10
const PROMISE_BROKEN := 15
const PETITION_SPOT_RINGS := 12     # rings searched round the anchor for the granted public work
const PETITION_SPOT_CHECKS := 24    # full placement checks at most (the rest are cheap blocked-tile skips)
## Lane gov-laws: bounties. Owen posts "N units of res, R meals per 10 delivered", paid from the public food to the
## deliverer's family. At most BOUNTY_MAX open. A taker's gather load carries owner -(id * BOUNTY_CO + hid) so the
## delivery can be credited to the bounty (public stock) and paid; BOUNTY_CO > any household id.
const BOUNTY_MAX := 3
const BOUNTY_RES := [Defs.Res.FOOD, Defs.Res.LOGS, Defs.Res.STONE]
const BOUNTY_UNITS_MIN := 10
const BOUNTY_UNITS_MAX := 500
const BOUNTY_REWARD_MAX := 50
const BOUNTY_CO := 1 << 20
const RATION_SAT_FOOD := 0          # rations never count toward tier 1 (anti free-rider)

# --- Land use (plan 2.2) ------------------------------------------------------------------------------------
enum Zone { OPEN, HOMES, FARMS, WORKSHOPS, RESERVE }
const ZONE_NAMES := ["open", "homes", "farms", "workshops", "reserve"]
const TRAIL_MAX := 255
const TRAIL_WORN := 48              # wear at which a tile reads as a trail
## Tiles visited by the decay slice each tick. TUNING (cit0, CPU): was 256, a 256-step GDScript loop every tick
## (most of the 0.10 ms average on its own) that also wore a trail away in 65 ticks (277 wear a game day, more than
## a busy path gets walked). 32: a sweep of the 129 x 129 radius every ~520 ticks, about 35 wear a game day.
const TRAIL_DECAY_PER_TICK := 32
const VALUE_CELL := 8               # land value cell size (tiles)
## Buildings or cells per value-sweep tick. TUNING (cit0, CPU): was 16 (a cell reads 16 road tiles from the host,
## so up to 256 host calls a tick and a full refresh every ~1 s); 2 refreshes the whole value map every ~5-10 s.
const VALUE_CELLS_PER_TICK := 2

# --- Planner budget (plan 1.7) ------------------------------------------------------------------------------
## Planner budget units a tick: one building read, one 8-tile patch row (8 host reads) or one scan candidate
## (PLAN_SCAN_COST units: its footprint and 1-tile ring, about 60 host reads). TUNING (cit0, CPU): was 64 units with
## a candidate costing 1, i.e. up to ~4,000 host calls in one tick, ten times the 0.40 ms worst-tick budget. Now
## <= ~256 host reads a tick; a home search (~840 candidates) takes ~7 s of game time instead of ~0.5 s.
const PLAN_CHEAP_PER_TICK := 32
const PLAN_SCAN_COST := 8
const PLAN_FULL_EVERY := 4
const ECON_SLOT_TICKS := 750
const ECON_SLOT_GUARD := 12
const PLAN_HOME_RING_MAX := 14      # rings searched round the anchor (tiles)
const PLAN_PATCH_RADIUS := 24       # gatherable patch search radius

# --- Market day (plan 1.5) ----------------------------------------------------------------------------------
const MARKET_FROM_DAY := 2
const MARKET_TIME := Defs.NIGHT_START / 2      # noon of the daylight
const MARKET_MIN_BP := 5000
const MARKET_MAX_BP := 20000
const MARKET_PASSES := 2
## Lane store-sells: the stock the town store never sells to families below (on top of what its own sites, the first
## woodcutter and the shelter grants need): the dearest building of the first days, a sawmill (90 logs, 30 stone) or a
## town hall (100 planks, 20 cloth, 80 cut stone), can still be placed at once after any sale.
const STORE_BASE := {Defs.Res.LOGS: 90, Defs.Res.PLANKS: 100, Defs.Res.CUT_STONE: 80, Defs.Res.CLOTH: 20}
const STORE_BASE_REST := 30
## Lane store-fix: family sites the store's sale looks at in one tick, and loans (one site can be both). A town with
## fewer is served in the tick that ends the market; 150 building families take about 19 ticks more.
const STORE_SALES_PER_TICK := 16

static func store_base(r: int) -> int:
	return int(STORE_BASE.get(r, STORE_BASE_REST))

# --- Starting party (plan 5; Owen 12-05: Easy 30 / Normal 20 / Hard 10). Index = Defs.Difficulty. ---------
## families: [adults, children, elders] each; supplies per head: logs 9, stone 2, food 7 (public, in the crate).
const PARTY := [
	{"families": [[2, 2, 0], [2, 1, 1], [2, 2, 0], [2, 0, 1], [2, 2, 0], [2, 1, 0], [2, 1, 1], [2, 1, 1]], "campfire": true},
	{"families": [[2, 2, 0], [2, 0, 1], [2, 2, 0], [2, 0, 0], [2, 1, 0], [2, 1, 1]], "campfire": true},
	{"families": [[2, 2, 0], [2, 1, 0], [2, 0, 1]], "campfire": false},
]
const SUPPLY_PER_HEAD := [9, 2, 7]   # logs, stone, food
const CRATE_BASE := 250
const CRATE_PER_HEAD := 12
const CHILD_AGE_DAYS := [0, 20]
const ELDER_AGE_DAYS := [84, 100]

## The landing party for a difficulty: {"families": [[a, c, e], ...], "people": n, "supplies": Array(RES),
## "crate": capacity, "campfire": bool}.
static func party(difficulty: int) -> Dictionary:
	var p: Dictionary = PARTY[clampi(difficulty, 0, PARTY.size() - 1)]
	var fams: Array = p["families"]
	var n := 0
	for f in fams:
		n += int(f[0]) + int(f[1]) + int(f[2])
	var sup: Array = []
	sup.resize(RES)
	sup.fill(0)
	sup[Defs.Res.LOGS] = SUPPLY_PER_HEAD[0] * n
	sup[Defs.Res.STONE] = SUPPLY_PER_HEAD[1] * n
	sup[Defs.Res.FOOD] = SUPPLY_PER_HEAD[2] * n
	return {"families": fams.duplicate(true), "people": n, "supplies": sup, "crate": CRATE_BASE + CRATE_PER_HEAD * n,
		"campfire": bool(p["campfire"])}

## Birth tick of a landing member (life stage ls: 0 adult, 1 child, 2 elder); adults use Families.arrival_fields.
static func arrival_born(tick: int, ls: int, id: int, seed: int) -> int:
	var span: Array = CHILD_AGE_DAYS if ls == 1 else ELDER_AGE_DAYS
	var days: int = int(span[0]) + hash3(seed ^ SALT_AGE, id, 0) % (int(span[1]) - int(span[0]) + 1)
	return tick - days * Defs.DAY_TICKS - hash3(seed ^ SALT_AGE, id, 1) % Defs.DAY_TICKS

# --- Hash (our own; families.gd's formula, stable across engine versions) -----------------------------------
const SALT_AGE := 0xc17a
const SALT_CREST := 0xc2e5
const SALT_PAIR := 0xb0a2
const SALT_SKILL := 0x5c1d   # v021-J1 jobs: starting skills
const SALT_HIRE := 0x41e0    # v021-J1 jobs: hiring tie salt (reserved; ties go to the lower aid)

static func hash3(a: int, b: int, c: int) -> int:
	var h := ((a & 0x7fffffff) * 374761393 + (b & 0x7fffffff) * 668265263 + (c & 0xffffffff) * 1103515245) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return (h ^ (h >> 15)) & 0x7fffffff

## Total cost of a kind in value points at base values.
static func cost_vp(kind: String) -> int:
	if not Defs.has_kind(kind):
		return 0
	return goods_vp(Defs.bdef(kind)["cost"])

## The base value of a list of goods.
static func goods_vp(c: Array) -> int:
	var v := 0
	for r in mini(c.size(), RES):
		v += int(c[r]) * int(BASE_VP[r])
	return v

static func is_private(kind: String) -> bool:
	return PRIVATE_KINDS.has(kind)

static func is_home(kind: String) -> bool:
	return HOME_KINDS.has(kind)

## Minutes past midnight for a day time in ticks, the HUD clock's way: the day part (0 .. NIGHT_START) runs
## 06:00-20:00, the night 20:00-06:00. Integer math, so the town log and the HUD clock (ui/survival_hud.gd
## clock_text, which calls this) agree to the minute. Text only: never in a state hash.
static func clock_mins(day_time: int) -> int:
	var t := posmod(day_time, Defs.DAY_TICKS)
	if t < Defs.NIGHT_START:
		return 360 + 840 * t / Defs.NIGHT_START
	return (1200 + 600 * (t - Defs.NIGHT_START) / (Defs.DAY_TICKS - Defs.NIGHT_START)) % 1440

## The first day time (ticks) at which the clock reads `mins` (0..1439): clock_mins backwards.
static func clock_ticks(mins: int) -> int:
	if mins >= 360 and mins < 1200:
		return ((mins - 360) * Defs.NIGHT_START + 839) / 840
	return Defs.NIGHT_START + (posmod(mins - 1200, 1440) * (Defs.DAY_TICKS - Defs.NIGHT_START) + 599) / 600

## "12:30" from a day time in ticks, the HUD clock's way (clock_mins).
static func clock_text(day_time: int) -> String:
	var mins := clock_mins(day_time)
	return "%02d:%02d" % [mins / 60, mins % 60]
