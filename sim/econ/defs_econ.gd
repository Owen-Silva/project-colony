extends RefCounted
## Economy definitions and every economy tunable in one place (model sections 2, 3, 6, 8).
## Values marked (unsure) are starting points for the harness tuning round; never hand-tune them elsewhere.
## Goods map onto Defs.RES_IDS by id string (works with 11 or 15 stage resources) plus econ-only goods.

const Defs = preload("res://sim/defs.gd")
const Levels = preload("res://sim/levels.gd")

# --- Time (model 2) ------------------------------------------------------------------------------------------
const HOUR_TICKS := 750                 # Defs.DAY_TICKS / 24: one econ hour = 25 real s at 1x
const SLOTS := 13                       # an hour's work is sliced over ticks 0..12 of the hour (one slot per tick)
const HOURS_PER_DAY := 24
const QUARTER_DAYS := 3
const YEAR_DAYS := 12                   # (unsure) 12 days = 2 real hours at 1x
const HOURS_PER_QUARTER := HOURS_PER_DAY * QUARTER_DAYS          # 72
const HOURS_PER_YEAR := HOURS_PER_DAY * YEAR_DAYS                # 288

# --- Money -----------------------------------------------------------------------------------------------------
const MILLS := 1000                     # mills per coin
const BP := 10000
const MONEY_LIMIT := 9007199254740992   # 2^53: every balance, loan and total stays below (JSON-safe)
const PRICE_MIN := 100                  # cheap goods stay >= 100 mills so a 1 % step is >= 1
const MAX_DAILY_MONEY := 1000000000     # command validator ceiling for per-day amounts (1M coins)

# --- Ledger accounts (model 2) --------------------------------------------------------------------------------
const ACC_GOV := 0
const ACC_BANK := 1
const ACC_HH := 2                       # + class (2..5)
const ACC_EXCH := 6                     # exchange settlement
const ACC_FOREIGN := 7                  # outside world (imports/exports); may go negative = net foreign claims
const ACC_FX := 8                       # + k, 8 slots (stage 6)
const FX_SLOTS := 8
const ACC_OFFICIAL := 16                # + role index (DE.ROLE_IDS): an official's personal account (salary, skims)
const OFFICIAL_SLOTS := 32
const ACC_FIRM := 48                    # + fid
const ACC_FIXED := 48                   # accounts below this always exist
const JOURNAL_CAP := 1024               # ledger journal ring (view/debug only, never saved)
const ACC_BATCH := -2                   # journal only: a market batch (many buyers -> many sellers, one cleared good)

## Flow periods for ledger.flow(tag, period).
const PER_DAY := 0
const PER_PREV_DAY := 1
const PER_QUARTER := 2
const PER_PREV_QUARTER := 3
const PER_YEAR := 4
const PER_PREV_YEAR := 5
const PER_COUNT := 6

## Ledger tags: every money move has one. Direction is fixed by the tag (e.g. TAX_* always payer -> GOV).
enum Tag { CHARTER, LEND, REPAY, WRITE_OFF, INTEREST_LOAN, INTEREST_DEP, WAGE, WAGE_PUBLIC, BENEFIT,
	TAX_INCOME, TAX_PROFIT, TAX_SALES, TAX_LAND, SALE_CONSUMER, SALE_B2B, SALE_GOV, SALE_EXPORT, IMPORT,
	STATE_SALE, STATE_BUY, CONSTRUCTION, CAPEX, CONTRACT_PAY, CONTRACT_PENALTY, SUBSIDY, DIVIDEND,
	SHARE_TRADE, EQUITY_IN, LIQUIDATION, RENT, FX, MISC, OFFICIAL_SALARY, CORRUPTION, SEIZURE }
const TAG_IDS := ["charter", "lend", "repay", "write_off", "interest_loan", "interest_dep", "wage", "wage_public",
	"benefit", "tax_income", "tax_profit", "tax_sales", "tax_land", "sale_consumer", "sale_b2b", "sale_gov",
	"sale_export", "import", "state_sale", "state_buy", "construction", "capex", "contract_pay", "contract_penalty",
	"subsidy", "dividend", "share_trade", "equity_in", "liquidation", "rent", "fx", "misc",
	"official_salary", "corruption", "seizure"]
const TAG_COUNT := 35
## Officials' money (L7): OFFICIAL_SALARY GOV -> ACC_OFFICIAL+role; CORRUPTION = a skim or bribe into an official's
## account (from GOV, a contract payment or a favoured firm), its cause = the decision it rode on; SEIZURE = recovered
## money when one is caught (ACC_OFFICIAL+role -> GOV). Ordinary transfers, so skimming is conserved and traceable.

## Causes: why a thing moved. Append only: saves keep the ids and a column per cause in the tallies.
enum Cause { NONE, DEMAND_UP, DEMAND_DOWN, SHORTAGE, GLUT, INPUT_COST, WAGE_COST, RATE, TAX, GOV_SPEND, GOV_CUT,
	CREDIT_TIGHT, CREDIT_EASY, FIRE, STORM, RAID, DEPLETION, TECH, POP_GROWTH, POP_DECLINE, TRADE, BANKRUPTCY,
	COMPETITION, POLICY, CHARTER, CONTRACT, EARNINGS, CONTROL, POWER, MIGRATION, PLAYER, SUBSISTENCE, OFFICIAL,
	CORRUPTION, SENTIMENT, DEFICIT,
	NO_ROAD, NO_POWER, FEW_SERVICES, LOW_LAND_VALUE, CROWDED, VACANT, DECAYED, NO_DISTRICT }   # v0.2.4 LV-C: building levels
const CAUSE_IDS := ["none", "demand_up", "demand_down", "shortage", "glut", "input_cost", "wage_cost", "rate", "tax",
	"gov_spend", "gov_cut", "credit_tight", "credit_easy", "fire", "storm", "raid", "depletion", "tech", "pop_growth",
	"pop_decline", "trade", "bankruptcy", "competition", "policy", "charter", "contract", "earnings", "control",
	"power", "migration", "player", "subsistence", "official", "corruption", "sentiment", "deficit",
	"no_road", "no_power", "few_services", "low_land_value", "crowded", "vacant", "decayed", "no_district"]
const CAUSE_COUNT := 44

## News / cause-log record kinds (ECON_CONTRACT 8.1).
enum NewsKind { CHARTER, PRICE_MOVE, WAGE_MOVE, FIRM_OPEN, FIRM_EXPAND, FIRM_MOTHBALL, FIRM_DISTRESS, FIRM_BANKRUPT,
	HIRE, LAYOFF, RATE_CHANGE, TAX_CHANGE, POLICY_CHANGE, SHOCK, CONTRACT_POSTED, CONTRACT_AWARDED, CONTRACT_DONE,
	CONTRACT_FAILED, LISTING, STOCK_MOVE, CONTROL_STAKE, PRIVATIZED, NATIONALIZED, RECESSION, RECOVERY, INFLATION,
	DEFLATION, FIN_CRISIS, MIGRATION, EXCHANGE_OPEN, OFFICIAL_HIRED, OFFICIAL_FIRED, OFFICIAL_DECISION,
	OFFICIAL_CAUGHT, INVESTIGATION, OFFICIAL_OVERRULED, OFFICIAL_RESIGNED, SCHOOL_ORDERED,   # last 3: v021-edminister
	DEMOLISHED,                                     # v0.2.4 LV-C: an empty building pulled down
	FOOD_LOW,                                       # econ-food: the public store runs out
	NOTABLE }                                       # lane notable (notables.gd)
const NEWS_IDS := ["charter", "price_move", "wage_move", "firm_open", "firm_expand", "firm_mothball", "firm_distress",
	"firm_bankrupt", "hire", "layoff", "rate_change", "tax_change", "policy_change", "shock", "contract_posted",
	"contract_awarded", "contract_done", "contract_failed", "listing", "stock_move", "control_stake", "privatized",
	"nationalized", "recession", "recovery", "inflation", "deflation", "fin_crisis", "migration", "exchange_open",
	"official_hired", "official_fired", "official_decision", "official_caught", "investigation",
	"official_overruled", "official_resigned", "school_ordered", "demolished", "food_low", "notable"]
const NEWS_RING := 512                  # saved cause/news ring entries
const NEWS_FIELDS := 8                  # [seq, h, kind, subject, cause, mag_bp, a, b]

## Indicators (econ.indicator(id), snapshot "ind"). After POP, the model 6.1 extras stats computes at day end:
## VAC_BP open jobs / (jobs + open jobs), VELOCITY GDP_Y / money x 100, CONFIDENCE 0..100, RENT price of a bed-day,
## HOUSING_VAC_BP free beds / beds, CREDIT_GROWTH_BP loan growth over the window, OUTPUT_GAP_BP employment gap at U_NAT.
enum Ind { GDP_Y, GDP_GROWTH_BP, CPI, INFL_BP, U_BP, RATE_BP, TREASURY, GOV_DEBT, MONEY, FIRMS, BANKRUPT_Y,
	DEBT_GDP_BP, STOCK_INDEX, WAGE_INDEX, POP, VAC_BP, VELOCITY, CONFIDENCE, RENT, HOUSING_VAC_BP, CREDIT_GROWTH_BP,
	OUTPUT_GAP_BP }
const IND_IDS := ["gdp_y", "gdp_growth_bp", "cpi", "infl_bp", "u_bp", "rate_bp", "treasury", "gov_debt", "money",
	"firms", "bankrupt_y", "debt_gdp_bp", "stock_index", "wage_index", "pop", "vac_bp", "velocity_x100", "confidence",
	"rent", "housing_vac_bp", "credit_growth_bp", "output_gap_bp"]
const IND_COUNT := 22
const IND_COUNT_V1 := 15                # saves before the extras joined DE.Ind (stats "xind" key, 15-wide history rows)
const INDEX_BASE := 10000               # CPI / wage index / stock index base value

## Exogenous shocks pushed by the colony (econ.push_shock); each is logged with its cause.
const SHOCK_FIRE := 0
const SHOCK_STORM := 1
const SHOCK_RAID := 2
const SHOCK_DEPLETION := 3
const SHOCK_TECH := 4
const SHOCK_POP := 5
const SHOCK_GONE := 6                    # rel-fix: the building on lot `subject` burned down or was destroyed (Firms.building_gone)
const SHOCK_CAUSE := [Cause.FIRE, Cause.STORM, Cause.RAID, Cause.DEPLETION, Cause.TECH, Cause.POP_GROWTH]

## Hash namespaces (F.hash3(seed, id, NS_*)): one per use so traits, names and headlines never correlate.
const NS_FIRM_TRAIT := 101
const NS_FIRM_RISK := 102
const NS_NAME := 103
const NS_HEADLINE := 104
const NS_CURRENCY := 105
const NS_OFFICIAL := 106

# --- Officials (DESIGN "Officials (optional)"; L7) -------------------------------------------------------------
## Each role owns the econ_* command types listed in "cmds". While a role is filled, the player's commands of those
## types are refused (fire the official to take control back) and the official issues them instead through
## econ.apply_official(role, cmd). Roles with no commands yet act through later stages (stage 5/6) or non-econ systems.
## "goods" narrows a command to some goods (the food minister only owns reserves of food-chain goods).
const ROLES := [
	{"id": "governor", "name": "Central bank governor", "cmds": ["econ_set_rate", "econ_set_rate_auto"], "stage": 4},
	{"id": "finance", "name": "Finance minister", "cmds": ["econ_set_tax"], "stage": 4},
	{"id": "works", "name": "Works minister", "cmds": ["econ_post_contract", "econ_award", "econ_auto_award", "econ_cancel_contract"], "stage": 4},
	{"id": "labour", "name": "Labour minister", "cmds": ["econ_set_min_wage", "econ_set_benefit", "econ_set_pub_wage", "econ_set_jobs"], "stage": 4},
	{"id": "trade", "name": "Trade minister", "cmds": [], "stage": 6},
	{"id": "planning", "name": "Planning and housing minister", "cmds": ["econ_zone_paint", "econ_approve_project", "econ_district_paint"], "stage": 4},
	{"id": "energy", "name": "Energy minister", "cmds": [], "stage": 4},
	{"id": "industry", "name": "Industry and research minister", "cmds": ["econ_set_subsidy"], "stage": 4},
	{"id": "food", "name": "Agriculture and food minister", "cmds": ["econ_set_reserve"], "goods": ["food", "wheat", "flour", "bread", "meat"], "stage": 4},
	{"id": "transport", "name": "Transport minister", "cmds": ["econ_set_freight_cap", "econ_freight_cover"], "stage": 4},
	{"id": "fund", "name": "Sovereign fund manager", "cmds": ["econ_buy_shares", "econ_sell_shares"], "stage": 4},
	{"id": "regulator", "name": "Markets regulator", "cmds": [], "stage": 4},
	{"id": "anticorruption", "name": "Anti-corruption chief", "cmds": [], "stage": 4},
	{"id": "statistics", "name": "Statistics chief", "cmds": [], "stage": 4},
	{"id": "defence", "name": "Defence minister", "cmds": [], "stage": 5},
	{"id": "foreign", "name": "Foreign minister", "cmds": [], "stage": 6},
	# v0.2.1 (lane v021-edminister): appended last so the other roles keep their index and candidate hashes. Runs the
	# school levers (the families' government's study_grant / post_bonus) and orders schools when seats run short.
	{"id": "education", "name": "Education minister", "cmds": ["econ_set_school"], "stage": 4},
]
const ROLE_IDS := ["governor", "finance", "works", "labour", "trade", "planning", "energy", "industry", "food",
	"transport", "fund", "regulator", "anticorruption", "statistics", "defence", "foreign", "education"]
const ROLE_COUNT := 17
const CANDIDATES_PER_ROLE := 3          # (unsure) shortlist size on the officials screen

# --- Households (model 3.2) ------------------------------------------------------------------------------------
enum Cls { LAB, SKL, PRO, OWN }
const CLS_COUNT := 4
const WORK_CLS := 3                     # LAB, SKL, PRO hold jobs; OWN lives on capital income
const CLS_IDS := ["lab", "skl", "pro", "own"]
const CLS_NAMES := ["Labour", "Skilled", "Professional", "Owners"]
const CLS_WAGE_MULT_BP := [10000, 18000, 30000, 0]
const OWN_SHARE_BP := 200               # owners = 2 % of pop at the charter
const PARTICIPATION_BP := 5500          # labour force share at the charter; moves 4500..7500 with real wages
const PARTICIPATION_MIN_BP := 4500
const PARTICIPATION_MAX_BP := 7500
const WAGE_LAB_START := 12000           # (unsure) mills/day: labour-class market wage guess at the charter
const POP_MAX_DAILY_BP := 200           # migration/births bounded +-2 %/day

# --- Needs (model 3.1): tier t is bought only after tiers < t are funded --------------------------------------
## Per capita per day in milli-units. Meal goods are substitutes (cheapest meal first) using Defs.MEAL_VALUE.
const NEEDS := [
	{"tier": 1, "need": "meals", "goods": ["food", "meat", "bread"], "per_cap_mu": 3000, "meals": true},
	{"tier": 2, "need": "shelter", "goods": ["shelter"], "per_cap_mu": 1000, "meals": false},
	{"tier": 2, "need": "clothing", "goods": ["cloth"], "per_cap_mu": 250, "meals": false},
	{"tier": 3, "need": "household", "goods": ["household"], "per_cap_mu": 100, "meals": false},
	{"tier": 4, "need": "luxury", "goods": ["luxury"], "per_cap_mu": 50, "meals": false},
	{"tier": 4, "need": "leisure", "goods": ["leisure"], "per_cap_mu": 200, "meals": false},
]
const TIERS := 4
const RETAIL_MARGIN_BP := 1800          # households pay price * (1 + margin) on tier 1-4 goods
const SAT_EMA_BP := 3333                # satisfaction EMA over ~3 days

# --- Goods (model 3.1): stage resources first (Defs.RES_IDS ids), then econ-only goods ------------------------
## chain: 0 raw, 1 intermediate, 2 final, 3 service. base: fallback price in mills when no sector derives one (unsure).
const GOOD_IDS := ["logs", "stone", "food", "planks", "wheat", "flour", "bread", "wool", "cloth", "meat", "cut_stone",
	"coal", "iron_ore", "iron", "parts", "household", "luxury", "shelter", "constr", "retail", "leisure", "freight",
	"steel", "bricks", "concrete", "glass", "electronics", "alloy"]
const GOOD_NAMES := ["Logs", "Stone", "Food", "Planks", "Wheat", "Flour", "Bread", "Wool", "Cloth", "Meat", "Cut stone",
	"Coal", "Iron ore", "Iron", "Parts", "Household goods", "Luxury goods", "Housing", "Construction", "Retail",
	"Leisure", "Freight", "Steel", "Bricks", "Concrete", "Glass", "Electronics", "Space alloy"]
const GOOD_CHAIN := [0, 0, 0, 1, 0, 1, 2, 0, 1, 0, 1, 0, 0, 1, 2, 2, 2, 3, 3, 3, 3, 3, 1, 1, 1, 1, 2, 2]
const GOOD_SERVICE := [false, false, false, false, false, false, false, false, false, false, false,
	false, false, false, false, false, false, true, true, true, true, true,
	false, false, false, false, false, false]
const GOOD_BASE := [300, 300, 300, 250, 250, 300, 600, 300, 900, 600, 900,
	400, 400, 1200, 3000, 6000, 15000, 2000, 1500, 500, 1200, 1500, 3000, 500, 600, 1000, 8000, 12000]
const G := 28
const G_V1 := 21                        # goods in a chartered save from before freight (forward-only upgrade on load)
## v0.2.4 LV-C: the six building-level goods (steel and the five level goods) are appended after freight, so every
## older id keeps its slot. A chartered save from v0.2.3 has G_V2 goods; loads pad every per-good array to G and open
## the new goods at their base prices (market._open_new_goods).
const G_V2 := 22
const LEVEL_GOOD0 := 22                 # first of the six level goods (steel)

# --- Freight (v0.2.3 freight round 1; research/freight-market-design.md) ----------------------------------------
## Good 21 is space on a boat or plane: a service sold in slots of FREIGHT_SLOT crates (= the transport load unit).
## Its price is mills per slot, one national price per player economy. It never goes through order/bid/supply_add
## (see market.freight_*); it never enters the CPI basket, reserves, supply contracts or a build's materials.
const FREIGHT := 21
const FREIGHT_SLOT := 20                # crates per slot (= DT.LOAD_UNIT)
const FREIGHT_SHOWN := true             # v023-freightui: the Freight page ships; every screen lists freight (UI-only flag)

## Whether screens list good g (freight stays off every page until its own screens ship).
static func good_shown(g: int) -> bool:
	return g >= 0 and g < G and (g != FREIGHT or FREIGHT_SHOWN)
## Cost floor per slot (unsure, first guess): crew time x the labour wage, plus fuel and boat wear in mills.
## Round 2 replaces it with the capacity-weighted cost of the real fleet (market.freight_cost_set).
const FREIGHT_CREW_BP_SLOT := 500       # 1/20 of a crew-day per slot
const FREIGHT_FUEL_WEAR_SLOT := 600     # mills per slot

## Freight round 2 (sim/econ/freight.gd: money, carrier companies, the Transport minister's cap). Vessel kinds as
## sim/transport/defs_transport.gd (0 barge, 1 cargo ship, 2 cargo plane); test_freight_money checks they agree.
const FV_IDS := ["barge", "ship", "plane"]
const FV_SLOTS := [6, 20, 2]            # = DT.slot_cap
const FV_CREW := [1, 3, 2]              # = DT.crew_of (crew per vessel, paid every day the vessel is in service)
const FV_FUEL_TILES := [60, 30, 40]     # = DT vdef fuel_tiles: boats and planes all burn fuel (Owen 12-14)
const FV_TRIPS := [4, 2, 6]             # (unsure) legs a vessel sails a day on a typical route
const FV_VALUE := [24000, 120000, 90000]   # (unsure) new vessel value, mills (what the company pays the yard)
const FREIGHT_WEAR_BP_DAY := 50         # (unsure) book wear: a vessel loses 0.5 % of its value a day
const FREIGHT_FUEL_BASE := 600          # (unsure) mills per fuel unit with the town's tanks comfortable
const FREIGHT_FUEL_COMFORT := 100       # fuel in town stock below which fuel costs more (up to 2x when empty)
const FREIGHT_PORT_DUE := 50            # mills a leg pays a public port (berth dues to the town)
const FREIGHT_MARGIN_BP := 1500         # a private line's markup on its own cost (it never quotes above the national)
const FREIGHT_DIV_BP := 5000            # share of after-tax profit paid to the owning family
const FREIGHT_RESERVE_DAYS := 5         # days of cash costs a company keeps before it pays a dividend
const FREIGHT_START_DAYS := 10          # working capital a new company starts with: days of crew wages
# v023-freight4 Job B: a family founds a freight company at a port with unmet freight (Owen 12-14, "Accept all recs").
const FREIGHT_FOUND_RUN := 3            # day closes in a row with unmet freight at the port
const FREIGHT_FOUND_MARGIN_PCT := 115   # the national freight price must be >= 115% of the route's cost floor
const FREIGHT_FOUND_GAP_DAYS := 10      # at most one founding per port per 10 days
const FREIGHT_FOUND_MAX := 6            # and 6 per town
const FREIGHT_FOUND_WAGE_DAYS := 30     # the founder can pay the vessel + 30 days of its crew's wages
const FREIGHT_GOOD_FALLBACK := 1000     # mills a unit for a vessel good with no market price
const FREIGHT_FAM_SPEND_BP := 1000      # a family spends this share of its wallet a day (into the owners' households)
const FREIGHT_LATE_DAYS := 3            # days in a row with unpaid bills before a company is bankrupt
const FREIGHT_NAT_PREMIUM_BP := 2000    # nationalising pays fair value + 20 %
const FREIGHT_HEAD_DAYS_MIN := 120      # a family head runs the company 10..30 years (YEAR_DAYS 12)
const FREIGHT_HEAD_DAYS_MAX := 360
const FREIGHT_NO_HEIR_BP := 1500        # chance a head dies with no heir (the town takes the lines over)
const FREIGHT_CAP_MAX := 1 << 30        # cap bound for validation (mills per slot)
const NS_FREIGHT := 107                 # hash namespace: family names, heads' lifespans, heirs
const NS_NOTABLE := 108                 # hash namespace: notable people's names (notables.gd)
const MARKUP_BP := 2000                 # base price = (labour + materials) * 1.2 (model 11.1)

## Market order categories (demand_cat[g][5]).
const CAT_HOUSEHOLD := 0
const CAT_INPUT := 1
const CAT_CONSTRUCTION := 2
const CAT_GOV := 3
const CAT_EXPORT := 4
const CAT_COUNT := 5

# --- Zones (model 7.2) -----------------------------------------------------------------------------------------
const Z_NONE := 0
const Z_RES := 1
const Z_COM := 2
const Z_IND := 3
const Z_FARM := 4
const Z_COUNT := 5
const Z_IDS := ["none", "res", "com", "ind", "farm"]
const ZONE_PAINT_MAX := 4096            # tiles per zone_paint command
const DISTRICT_MAX := 4096              # tower district tiles per city

# --- Firms (model 3.3) -----------------------------------------------------------------------------------------
const FS_FREE := 0
const FS_BUILDING := 1
const FS_ACTIVE := 2
const FS_MOTHBALL := 3
const FS_DISTRESS := 4
const FS_LIQUIDATING := 5
const FS_IDS := ["free", "building", "active", "mothball", "distress", "liquidating"]
const MAX_INPUTS := 3                   # input slots per firm (inv_in is flat fid * MAX_INPUTS + k)
## v0.2.4 LV-C: a firm's level is its building's level (research/building-levels.md 4.4). Its jobs / output / capex
## weight is Levels.econ_mult_bp of the sector's level kind (homes by beds, producers 2^(L-1)); sectors with no ladder
## (builder, shop, tavern, ...) double per level up to LEVEL_NOLADDER_MAX. LEVEL_TOP bounds every table by level.
const LEVEL_TOP := 7
const LEVEL_NOLADDER_MAX := 5
const LEVEL_KIND := {"housing": "house"}   # the map kind a sector's level ladder is read from
const BED_SCALE := 5                   # econ people per map bed (= colony.ECON_SCALE)
const TRAIT_EFF_MIN := 8500
const TRAIT_EFF_MAX := 11500
const INPUT_COVER_DAYS := 8
const FIRMS_CAP_START := 64             # SoA arrays grow by doubling

## Sector table (model 3.1). kind = Defs building kind (or econ-only kind), out = good id, inputs = [[good id, mu per
## unit out]], jobs = workers at level 1, cls_bp = job mix [LAB, SKL, PRO], upd = units per worker-day fallback when the
## building has no Defs recipe (recipe buildings derive it: DAY_TICKS * out_n / ticks), build_h = build hours.
const SECTORS := [
	{"kind": "woodcutter", "out": "logs", "in": [], "jobs": 2, "cls_bp": [10000, 0, 0], "upd": 40, "build_h": 24, "zone": Z_IND, "deposit": false},
	{"kind": "quarry", "out": "stone", "in": [], "jobs": 2, "cls_bp": [10000, 0, 0], "upd": 40, "build_h": 30, "zone": Z_IND, "deposit": true},
	{"kind": "forager", "out": "food", "in": [], "jobs": 2, "cls_bp": [10000, 0, 0], "upd": 40, "build_h": 20, "zone": Z_FARM, "deposit": false},
	{"kind": "farm", "out": "wheat", "in": [], "jobs": 2, "cls_bp": [10000, 0, 0], "upd": 50, "build_h": 24, "zone": Z_FARM, "deposit": false},
	{"kind": "ranch", "out": "wool", "in": [], "jobs": 2, "cls_bp": [10000, 0, 0], "upd": 20, "build_h": 30, "zone": Z_FARM, "deposit": false},
	{"kind": "butcher", "out": "meat", "in": [], "jobs": 2, "cls_bp": [8000, 2000, 0], "upd": 20, "build_h": 30, "zone": Z_FARM, "deposit": false},
	{"kind": "sawmill", "out": "planks", "in": [["logs", 500]], "jobs": 2, "cls_bp": [5000, 5000, 0], "upd": 60, "build_h": 36, "zone": Z_IND, "deposit": false},
	{"kind": "mill", "out": "flour", "in": [["wheat", 1000]], "jobs": 2, "cls_bp": [5000, 5000, 0], "upd": 60, "build_h": 36, "zone": Z_IND, "deposit": false},
	{"kind": "bakery", "out": "bread", "in": [["flour", 1000]], "jobs": 2, "cls_bp": [5000, 5000, 0], "upd": 60, "build_h": 36, "zone": Z_COM, "deposit": false},
	{"kind": "weaver", "out": "cloth", "in": [["wool", 2000]], "jobs": 2, "cls_bp": [5000, 5000, 0], "upd": 30, "build_h": 30, "zone": Z_IND, "deposit": false},
	{"kind": "mason", "out": "cut_stone", "in": [["stone", 2000]], "jobs": 2, "cls_bp": [5000, 5000, 0], "upd": 30, "build_h": 30, "zone": Z_IND, "deposit": false},
	{"kind": "mine", "out": "iron_ore", "in": [], "jobs": 3, "cls_bp": [9000, 1000, 0], "upd": 20, "build_h": 48, "zone": Z_IND, "deposit": true},
	{"kind": "coal_mine", "out": "coal", "in": [], "jobs": 3, "cls_bp": [9000, 1000, 0], "upd": 20, "build_h": 48, "zone": Z_IND, "deposit": true},
	{"kind": "smelter", "out": "iron", "in": [["iron_ore", 2000], ["coal", 1000]], "jobs": 2, "cls_bp": [3000, 7000, 0], "upd": 10, "build_h": 48, "zone": Z_IND, "deposit": false},
	{"kind": "machine_shop", "out": "parts", "in": [["iron", 1000]], "jobs": 2, "cls_bp": [0, 8000, 2000], "upd": 5, "build_h": 60, "zone": Z_IND, "deposit": false},
	{"kind": "workshop", "out": "household", "in": [["planks", 1000], ["cloth", 1000]], "jobs": 3, "cls_bp": [3000, 7000, 0], "upd": 4, "build_h": 40, "zone": Z_IND, "deposit": false},
	{"kind": "atelier", "out": "luxury", "in": [["parts", 1000], ["cloth", 1000]], "jobs": 3, "cls_bp": [0, 7000, 3000], "upd": 2, "build_h": 60, "zone": Z_COM, "deposit": false},
	{"kind": "housing", "out": "shelter", "in": [], "jobs": 1, "cls_bp": [10000, 0, 0], "upd": 30, "build_h": 48, "zone": Z_RES, "deposit": false},
	{"kind": "builder", "out": "constr", "in": [], "jobs": 6, "cls_bp": [7000, 3000, 0], "upd": 8, "build_h": 20, "zone": Z_IND, "deposit": false},
	{"kind": "shop", "out": "retail", "in": [], "jobs": 3, "cls_bp": [7000, 3000, 0], "upd": 100, "build_h": 30, "zone": Z_COM, "deposit": false},
	{"kind": "tavern", "out": "leisure", "in": [], "jobs": 3, "cls_bp": [8000, 2000, 0], "upd": 15, "build_h": 30, "zone": Z_COM, "deposit": false},
	# v0.2.4 LV-C: the six recipe kinds of building levels (sim/defs.gd BUILDINGS_LEVELS + the stage 4 steel mill).
	{"kind": "steel_mill", "out": "steel", "in": [["iron", 2000], ["coal", 1000]], "jobs": 3, "cls_bp": [3000, 7000, 0], "upd": 4, "build_h": 72, "zone": Z_IND, "deposit": false},
	{"kind": "kiln", "out": "bricks", "in": [["stone", 1000], ["coal", 500]], "jobs": 2, "cls_bp": [8000, 2000, 0], "upd": 20, "build_h": 30, "zone": Z_IND, "deposit": false},
	{"kind": "cement_works", "out": "concrete", "in": [["stone", 1500], ["coal", 500]], "jobs": 2, "cls_bp": [7000, 3000, 0], "upd": 20, "build_h": 40, "zone": Z_IND, "deposit": false},
	{"kind": "glassworks", "out": "glass", "in": [["stone", 2000], ["coal", 1000]], "jobs": 2, "cls_bp": [5000, 5000, 0], "upd": 10, "build_h": 40, "zone": Z_IND, "deposit": false},
	{"kind": "electronics_plant", "out": "electronics", "in": [["parts", 1000], ["glass", 1000]], "jobs": 2, "cls_bp": [0, 6000, 4000], "upd": 2, "build_h": 60, "zone": Z_IND, "deposit": false},
	{"kind": "alloy_foundry", "out": "alloy", "in": [["steel", 2000], ["parts", 1000]], "jobs": 2, "cls_bp": [0, 6000, 4000], "upd": 1, "build_h": 72, "zone": Z_IND, "deposit": false},
]

# --- Government and bank (model 3.4) ---------------------------------------------------------------------------
const TAX_WHICH := ["income", "profit", "sales", "land"]
const TAX_CAP_BP := [6000, 5000, 3000, 500]
const TAX_START_BP := [1500, 2000, 500, 50]          # (unsure)
const TAX_INCOME_CLS_START_BP := [1000, 1500, 2500, 3000]   # progressive by default (unsure)
const RATE_START_BP := 400              # policy rate at the charter (unsure)
const RATE_MAX_BP := 5000
const SUBSIDY_MAX_BP := 5000
const BENEFIT_START_BP := 4000          # unemployment benefit = 40 % of the labour wage (ON at charter)
const CHARTER_GOV_DAYS := 60            # treasury grant = 60 days of public payroll
const CHARTER_OWN_DAYS := 40            # owners = 40 days of tier 1-3 needs for the whole pop, x 2
const CHARTER_OWN_MULT := 2
const CHARTER_HH_DAYS := 5              # each working class = 5 days of subsistence for its members

## Public-job class mix for stage 1-3 buildings that are not in SECTORS (storage, research...).
const PUBLIC_DEFAULT_CLS_BP := [7000, 3000, 0]

# --- Market (market.gd: price update, retail margin, price history) ------------------------------------------------
const COVER_TARGET_D := 3             # days of sales the market wants on offer
const K_SHORT_BP := 400               # move_bp per 100 % unmet demand (model 0.04)
const K_GLUT_BP := 200                # move_bp per 100 % glut (model 0.02)
const K_COST_BP := 2500               # share of the cost gap closed per day (model 0.25)
const K_COMP_BP := 500                # competition: share of the excess margin given back per day
const MIN_MARGIN_BP := 1000           # cost push aims at ref_cost x 1.10
const COMP_MARGIN_BP := 5000          # competition bites above ref_cost x 1.50 when there is no shortage
const COMP_SHORT_MAX_BP := 500
const MAX_STEP_BP := [150, 200, 200, 100]   # per day by DE.GOOD_CHAIN (raw, intermediate, final, service)
const GUARD_LO_BP := 5000             # price stays in [ref_cost x 0.5, ref_cost x 5] (loose guardrail)
const GUARD_HI_BP := 50000
const REF_COST_EMA_BP := 1500         # ref_cost follows the unit cost anchor (daily EMA)
const SALES_EMA_BP := 3333
const SHORT_EMA_BP := 5000
const PRICE_LOG_BP := 200             # PRICE_MOVE news once a good's unlogged drift reaches 2 %
const RETAIL_MIN_BP := 800
const RETAIL_MAX_BP := 3500
const RETAIL_STEP_BP := 25
const IDLE_OK_BP := 2000              # services: up to 20 % of the day's capacity unsold is normal (no glut)
const PH_DAYS := 32                   # daily close price ring (charts, 7-day moves, CPI attribution)

# --- Labour market (labor.gd: quits, hires, Phillips wage rule) ----------------------------------------------------
const QUIT_BP := 80                   # base turnover per day (0.8 % of workers look around)
const U_NAT_BP := 500                 # unemployment where wages are flat with no vacancies (shared: wages, migration,
                                      # saving, class mobility, confidence)
const K_WAGE_BP := 800                # daily wage move per 100 % labour-market tightness (0.08)
const K_INDEX_BP := 3000              # share of the day's CPI change passed into wages
const WAGE_UP_MAX_BP := 100           # per day
const WAGE_DOWN_MAX_BP := 15          # per day (wages are sticky down)
const DOWN_STICKY_BP := 2000          # downward pressure counts a fifth ...
const U_CUT_BP := 800                 # ... and only once unemployment is above 8 % (shared: above it pay is cut AND
                                      # people leave, households.gd migration)
const WAGE_LOG_BP := 200              # WAGE_MOVE news once a class's unlogged drift reaches 2 %
const WEEK_KEEP_BP := 8571            # decaying weekly tallies keep 6/7 a day

# --- Households (households.gd: saving, participation, migration; U_NAT_BP, U_CUT_BP above) ---------------------
const BASE_SAVE_BP := [500, 800, 1200, 3000]   # saving rate out of income by class
const K_RATE_SAVE_BP := 5000          # +0.5 bp saving per bp of policy rate above neutral
const R_NEUTRAL_BP := 400
const K_UNC_SAVE_BP := 5000           # +0.5 bp saving per bp of the class's unemployment above U_NAT_BP
const SAVE_MIN_BP := 0
const SAVE_MAX_BP := 6000
const BUFFER_DAYS := 6                # deposits kept back: 6 days of tier 1-2 needs
const MPC_WEALTH_BP := [300, 300, 300, 20]   # share of deposits above the buffer spent per day (owners invest)
const LUX_MAX_X := 30                 # tier 4 absorbs leftover budget up to 30 x its base per-capita need
const INC_EMA_BP := 5000
const K_PART_BP := 2000               # participation moves 0.2 bp per bp of (wage / reservation - 1)
const PART_STEP_BP := 50              # participation moves at most 0.5 pt a day
const RESERV_DEP := 18000             # reservation wage covers tier 1-2 needs for 1.8 people (dependants)
const RESERV_BENEFIT_BP := 12000      # ... and at least 1.2 x the unemployment benefit
const MIGR_MAX_BP := 30               # net migration at most 0.3 % of a class a day (contract bound: 2 %)
const MIGR_SAT_OK_BP := 9000          # tier 1-2 satisfaction above this pulls people in
const K_MIGR_SAT_BP := 100            # migration bp per bp of satisfaction gap ...
const K_MIGR_U_BP := 300              # ... and per bp of unemployment gap (U_NAT - u)
const TRAIN_MAX_BP := 20              # class mobility: at most 0.2 % of the source class a day (at least 1 worker)

# --- Lookups -----------------------------------------------------------------------------------------------------

## v0.2.4 LV-C: the Defs / Levels kind sector si's buildings climb (housing -> house; others their own kind).
static func level_kind(si: int) -> String:
	var k := String(SECTORS[si].kind)
	return String(LEVEL_KIND.get(k, k))

## Highest level a sector-si firm can reach by its ladder (before research: host.econ_level_max gates that).
static func level_max(si: int) -> int:
	var m := Levels.max_level(level_kind(si))
	return clampi(m, 1, LEVEL_TOP) if m >= 1 else LEVEL_NOLADDER_MAX

## Jobs / output / capex weight of a sector-si firm at level lvl, in bp of level 1 (lvl clamped to 1..level_max).
static func level_mult_bp(si: int, lvl: int) -> int:
	var k := level_kind(si)
	var l := clampi(lvl, 1, level_max(si))
	if Levels.has_levels(k):
		return maxi(BP, Levels.econ_mult_bp(k, l))
	return BP << (l - 1)

static func good(id: String) -> int:
	return GOOD_IDS.find(id)

## Defs resource index of good g, or -1 if this build has no such stage resource (e.g. coal before stage 3).
static func res_of(g: int) -> int:
	if g < 0 or g >= G:
		return -1
	return Defs.RES_IDS.find(GOOD_IDS[g])

## Econ good index of Defs resource r, or -1.
static func good_of_res(r: int) -> int:
	if r < 0 or r >= Defs.RES_IDS.size():
		return -1
	return GOOD_IDS.find(Defs.RES_IDS[r])

static func sector(kind: String) -> int:
	for i in SECTORS.size():
		if SECTORS[i].kind == kind:
			return i
	return -1

## Goods in chain order (raw -> intermediate -> final -> services), ties by index. Fixed, so computed once per call site.
static func chain_order() -> PackedInt32Array:
	var out := PackedInt32Array()
	for c in 4:
		for g in G:
			if GOOD_CHAIN[g] == c:
				out.append(g)
	return out

## A stage-1..3 recipe makes ~200 planks a worker-day (a hand-run workshop); the economy scales it to this share.
const RECIPE_UPD_SCALE_BP := 2500

## Units one worker makes per day in sector si: from the Defs recipe when the building has one, else the table.
static func units_per_worker_day(si: int) -> int:
	var s: Dictionary = SECTORS[si]
	var b = Defs.BUILDINGS.get(s.kind)
	if typeof(b) == TYPE_DICTIONARY and typeof(b.get("recipe")) == TYPE_DICTIONARY:
		var rc: Dictionary = b.recipe
		var ticks := int(rc.get("ticks", 0))
		if ticks > 0:
			return maxi(1, Defs.DAY_TICKS * int(rc.get("out_n", 1)) / ticks * RECIPE_UPD_SCALE_BP / BP)
	return int(s.upd)

## Inputs of sector si as [[good, mu per unit out]]: from the Defs recipe (single input) when there is one.
static func sector_inputs(si: int) -> Array:
	var s: Dictionary = SECTORS[si]
	var b = Defs.BUILDINGS.get(s.kind)
	if typeof(b) == TYPE_DICTIONARY and typeof(b.get("recipe")) == TYPE_DICTIONARY:
		var rc: Dictionary = b.recipe
		var gi := good_of_res(int(rc.get("in", -1)))
		var out_n := maxi(1, int(rc.get("out_n", 1)))
		if gi >= 0:
			return [[gi, int(rc.get("in_n", 1)) * 1000 / out_n]]
	var out: Array = []
	for pair in s["in"]:
		out.append([good(pair[0]), int(pair[1])])
	return out

## Daily wage of one worker of sector si at labour wage w_lab (mills/day), mixing classes by cls_bp.
static func sector_wage(si: int, w_lab: int) -> int:
	var mix: Array = SECTORS[si].cls_bp
	var w := 0
	for c in WORK_CLS:
		w += int(mix[c]) * int(CLS_WAGE_MULT_BP[c]) / BP * w_lab / BP
	return w

## Daily wage of one worker of sector si at the given per-class wages (mills/day, wages[c] for c < WORK_CLS), mixed
## by the sector's cls_bp. sector_wage prices every class at its base multiple of the labour wage; this one takes the
## premiums the labour market actually pays (market.sector_wage_now delegates here).
static func sector_wage_at(si: int, wages: PackedInt64Array) -> int:
	var mix: Array = SECTORS[si].cls_bp
	var out := 0
	for c in WORK_CLS:
		out += int(mix[c]) * wages[c] / BP
	return out

## Base prices from valued recipes (model 11.1): (labour + materials) * (1 + MARKUP), in chain order, floored at
## PRICE_MIN; goods no sector makes keep GOOD_BASE. Pure function of the tunables and Defs.
static func base_prices(w_lab: int = WAGE_LAB_START) -> PackedInt64Array:
	var p := PackedInt64Array()
	p.resize(G)
	for g in G:
		p[g] = int(GOOD_BASE[g])
	for g in chain_order():
		var si := -1
		for i in SECTORS.size():
			if SECTORS[i].out == GOOD_IDS[g]:
				si = i
				break
		if si < 0:
			continue
		var labour := sector_wage(si, w_lab) / maxi(1, units_per_worker_day(si))
		var mat := 0
		for pair in sector_inputs(si):
			if int(pair[0]) >= 0:
				mat += p[int(pair[0])] * int(pair[1]) / 1000
		var price := (labour + mat) * (BP + MARKUP_BP) / BP
		p[g] = maxi(PRICE_MIN, price)
	return p

## Subsistence cost per person per day at prices p (cheapest meal good, by MEAL_VALUE), in mills.
static func subsistence_cost(p: PackedInt64Array) -> int:
	var best := 0
	for id in NEEDS[0].goods:
		var g := good(id)
		var r := res_of(g)
		var mv: int = int(Defs.MEAL_VALUE[r]) if r >= 0 and r < Defs.MEAL_VALUE.size() else 1
		mv = maxi(1, mv)
		var per_meal: int = p[g] / mv
		if best == 0 or per_meal < best:
			best = per_meal
	return best * int(NEEDS[0].per_cap_mu) / 1000

## Cost per person per day of tiers 1..max_tier at prices p (mills), retail margin included.
static func needs_cost(p: PackedInt64Array, max_tier: int) -> int:
	var total := subsistence_cost(p)
	for n in NEEDS:
		if int(n.tier) <= 1 or int(n.tier) > max_tier:
			continue
		var g := good(n.goods[0])
		total += p[g] * int(n.per_cap_mu) / 1000
	return total * (BP + RETAIL_MARGIN_BP) / BP
