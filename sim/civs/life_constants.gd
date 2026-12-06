extends RefCounted
## ONE life clock for every people on the planet (lane civs2, 2026-12-05): the player's families
## (lane families, sim/families.gd) and every other civilization's macro sim (sim/civs/civ_life.gd)
## read these constants, so a child grows up, an adult grows old and an elder dies on the same clock
## everywhere. DESIGN "Families, aging, migrants" + "Economy feel" (one game year ~ 2 real hours at 1x).
## Change a number here and both sides move together; never copy them into another file.

const Defs = preload("res://sim/defs.gd")

# --- Calendar -----------------------------------------------------------------------------------
const DAY_TICKS := Defs.DAY_TICKS            # 18000 ticks = one game day (10 real min at 1x)
const DAYS_PER_YEAR := 12                    # one game year = 12 game days (2 real hours at 1x)
const YEAR_TICKS := DAY_TICKS * DAYS_PER_YEAR
const DAYS_PER_SEASON := 3                   # spring, summer, autumn, winter: 3 days each
const SEASON_NAMES := ["spring", "summer", "autumn", "winter"]

# --- Life stages (game years) ---------------------------------------------------------------------
const CHILD_YEARS := 2                       # born -> working adult ("grow up in about 2 game years")
const ELDER_AGE_YEARS := 14                  # adult -> elder (slower: works at ELDER_WORK_PCT)
const OLD_AGE_YEARS := 19                    # mean age at death of old age (elders die over the span below)
const ADULT_YEARS := ELDER_AGE_YEARS - CHILD_YEARS       # 12 working years
const ELDER_YEARS := OLD_AGE_YEARS - ELDER_AGE_YEARS     # 5 years as an elder, on average
const ELDER_WORK_PCT := 50                   # an elder works at half an adult's pace
const CHILD_FOOD_PCT := 50                   # a child eats half an adult's food

# --- Births and background deaths (per 100 people of the band per game year) ------------------
## Births when a home, food and calm are all there (couples ~ adults / 2: about 0.8 children per
## couple per year). Hunger, crowding and unrest scale it down; famine stops it.
const BIRTHS_PER_100_ADULTS_YEAR := 40
const CHILD_DEATHS_PER_100_YEAR := 2         # illness, accidents (fed and housed)
const ADULT_DEATHS_PER_100_YEAR := 1

# --- Helpers --------------------------------------------------------------------------------------
static func day_of(tick: int) -> int:
	return tick / DAY_TICKS

static func year_of(tick: int) -> int:
	return tick / YEAR_TICKS

## 0 spring, 1 summer, 2 autumn, 3 winter (a new game starts on the first day of spring).
static func season_of(tick: int) -> int:
	return (day_of(tick) % DAYS_PER_YEAR) / DAYS_PER_SEASON

static func season_name(tick: int) -> String:
	return SEASON_NAMES[season_of(tick)]
