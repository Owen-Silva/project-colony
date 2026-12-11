extends RefCounted
## Self-running citizens: every constant of sim/citizens in one place (CITIZENS_CONTRACT.md). Integer only.
## Numbers follow research/self-running-citizens.md sections 1.3-1.7 and 5; tunables are marked.

const Defs = preload("res://sim/defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")

const BP := 10000
const RES := Defs.RES_COUNT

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
	40, 120, 60, 90, 80, 160, 600]   # v0.2.1 L3: saltpeter, steel, oil, fuel, gunpowder, explosive, engine
## The tier a good serves (-1 = none: trade value only). Building materials serve shelter (through projects).
const GOOD_TIER := [Tier.SHELTER, Tier.SHELTER, Tier.FOOD, Tier.SHELTER, -1, -1, Tier.FOOD, -1, Tier.COMFORT,
	Tier.FOOD, Tier.SHELTER, -1, -1, -1, Tier.TOOLS,
	-1, -1, -1, -1, -1, -1, -1]   # v0.2.1 L3 goods: trade value only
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

enum Job { NONE, BUILDING, COMMONS, SITE, CREW, BOUNTY }
const JOB_NAMES := ["idle", "work", "gather", "build", "crew", "bounty"]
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

static func hash3(a: int, b: int, c: int) -> int:
	var h := ((a & 0x7fffffff) * 374761393 + (b & 0x7fffffff) * 668265263 + (c & 0xffffffff) * 1103515245) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return (h ^ (h >> 15)) & 0x7fffffff

## Total cost of a kind in value points at base values.
static func cost_vp(kind: String) -> int:
	if not Defs.has_kind(kind):
		return 0
	var c: Array = Defs.bdef(kind)["cost"]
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

## "12:30" from a day time in ticks, the HUD clock's way (clock_mins).
static func clock_text(day_time: int) -> String:
	var mins := clock_mins(day_time)
	return "%02d:%02d" % [mins / 60, mins % 60]
