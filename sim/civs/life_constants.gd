extends RefCounted
## ONE life clock for every people on the planet (lane civs2, 2026-12-05; numbers from lane families by
## the lead's decision): the player's families (sim/families.gd) and every other civilization's macro sim
## (sim/civs/civ_life.gd) read these constants, so a child grows up, an adult grows old and an elder dies
## on the same clock everywhere. DESIGN "Families, aging, migrants" ("kids grow up in about 2 game years";
## old age shows in play) + "Economy feel" (one game year ~ 2 real hours at 1x).
## Change a number here and both sides move together; never copy them into another file.

const Defs = preload("res://sim/defs.gd")

# --- Calendar -----------------------------------------------------------------------------------
const DAY_TICKS := Defs.DAY_TICKS            # 18000 ticks = one game day (10 real min at 1x)
const YEAR_DAYS := 12                        # one game year = 12 game days (2 real hours at 1x)
const YEAR_TICKS := DAY_TICKS * YEAR_DAYS
const DAYS_PER_SEASON := 3                   # spring, summer, autumn, winter: 3 days each
const SEASON_NAMES := ["spring", "summer", "autumn", "winter"]

# --- Life stages (game days of age) ---------------------------------------------------------------
const ADULT_AGE_DAYS := 24                   # a child becomes a working adult at 2 years
const ELDER_AGE_DAYS := 84                   # an adult becomes an elder at 7 years
## Old age: from ELDER_AGE_DAYS on, the chance of dying each day is OLD_AGE_HAZARD per 10,000 for each
## day past elder age (day 1 past: 0.25%, day 24 past: 6%); typical lifespan ~108 days (~9 years).
const OLD_AGE_HAZARD := 25
const MAX_AGE_DAYS := 144                    # nobody lives past 12 years
const ELDER_WORK_PCT := 70                   # an elder works at 70% of an adult's pace
const ELDER_WALK_PCT := 75                   # ... and walks at 75% of an adult's speed
const CHILD_FOOD_PCT := 50                   # a child eats half an adult's food

# --- Births and background deaths -----------------------------------------------------------------
## Births when a home, food and calm are all there: about 0.9 children per couple per game year
## (couples ~ adults / 2). Hunger, crowding and unrest scale it down; famine stops it.
const BIRTHS_PER_100_COUPLES_YEAR := 90
const CHILD_DEATHS_PER_100_YEAR := 2         # illness, accidents (fed and housed)
const ADULT_DEATHS_PER_100_YEAR := 1

# --- Helpers --------------------------------------------------------------------------------------
static func day_of(tick: int) -> int:
	return tick / DAY_TICKS

static func year_of(tick: int) -> int:
	return tick / YEAR_TICKS

## 0 spring, 1 summer, 2 autumn, 3 winter (a new game starts on the first day of spring).
static func season_of(tick: int) -> int:
	return (day_of(tick) % YEAR_DAYS) / DAYS_PER_SEASON

static func season_name(tick: int) -> String:
	return SEASON_NAMES[season_of(tick)]

## Chance (per 10,000) that someone of `age_days` dies of old age today.
static func old_age_death_per_10k(age_days: int) -> int:
	if age_days >= MAX_AGE_DAYS:
		return 10000
	return clampi((age_days - ELDER_AGE_DAYS) * OLD_AGE_HAZARD, 0, 10000)

## Mean days an elder lives past ELDER_AGE_DAYS under the hazard above (~25): the macro sim's elder band
## dies at elders / this a day (it has no per-person ages).
static func elder_mean_days() -> int:
	var alive := 1000000                     # survivors per million entering old age
	var sum := 0
	for a in range(ELDER_AGE_DAYS, MAX_AGE_DAYS):
		sum += alive
		alive -= alive * old_age_death_per_10k(a + 1) / 10000
	return maxi(1, (sum + 500000) / 1000000)
