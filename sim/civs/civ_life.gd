extends RefCounted
## Every other civilization's life, simulated cheaply far away (lane civs2, 2026-12-05). Owned by
## sim/civs/civs.gd (civs.life). DESIGN "Families, aging, migrants" ("every civilization lives by the
## same rules"), "Trade" (civs trade with each other from day 1), "Economy feel" (causes, never dice).
##
## One coarse step per civ per game day (life clock: life_constants.gd), spread over the day: civ i of n
## steps at tick LIFE_PHASE0 + i * DAY_TICKS / n (mod the day), so no tick pays for two civs (n <= 50
## gives 360+ ticks between steps). sim.gd checks `next_due` every tick (one int compare) and calls
## step(tick, colony) only when a civ's day or a migrant group's arrival is due.
##
## A civ's day, in order (integer maths only; ids sorted wherever order matters; no sim.rng):
##  1 tech: the next tier on its fixed schedule once the civ has TECH_POP people; season and the region's rain (weather: a hash of region, year,
##    season: the one outside cause; everything else follows from it).
##  2 labour: workers = adults + elders at half pace; the farm share moves toward what feeds everyone
##    plus a seasonal reserve (fills up for winter), the rest make goods.
##  3 harvest = farmers x tech yield x land fertility x season x rain effect (irrigation from tech
##    dampens drought); farmers beyond the land's capacity add little (crowded land). Goods = crafters
##    x yield x materials. Everyone eats (children half); goods wear out per person.
##  4 trade: below its target stock a civ buys from the nearest partners in TRADE_RANGE that hold a
##    surplus above their own target: coin if both are iron age+, else barter with its own surplus of
##    the other good. Caravans lose 1% per TRADE_LOSS_TILES. Prices follow each civ's stock.
##  5 hunger: food that is still missing is famine: deaths (elders and children first), no births.
##  6 births (fed x room x calm), growing up, growing old, old age, background deaths.
##  7 stability drifts toward a target from food, goods, famine, crowding, recent crash, wealth.
##  8 push: famine / crash / crowding / unrest send emigrants; they gather into a group of MIN_GROUP+
##    that walks (MIGRANT_TILES_PER_DAY) to the best-pull destination among civs in MIGRATION_RANGE and
##    the player (families contract below) if within PLAYER_MIGRATION_RANGE. A refused remainder tries
##    the next best (MAX_TRIES) or walks home (or scatters if home has fallen). Frontier (lane civlife): a civ
##    with none of those troubles, within PLAYER_MIGRATION_RANGE of a colony whose pull is over FRONTIER_MIN_PULL,
##    sends a few young adults a day ("opportunity", _frontier_leave); their groups walk to the colony only.
##  9 collapse below COLLAPSE_POP: the civ falls, its settlements become ruins, the rest leave.
## Every event (bad harvest, famine, famine over, crash, collapse, growth, decline, tech, emigrants)
## carries a cause string, kept per civ (CIV_EVENTS_KEEP) and in `news` (NEWS_KEEP).
##
## Families contract (lane families, sim/families.gd; keep exactly): colony.families with
##   pull_score() -> int (0..100) and accept_migrants(group: Dictionary) -> int (accepted count), group =
##   {"from": civ id, "adults": int, "children": int, "elders": int, "reason": String}; reason is one of
##   "famine", "crash", "overcrowding", "unrest", "collapse" (the cause text: civs.summary(from).cause), or
##   "opportunity" (frontier: adults only, drawn by the colony's pull; lane civlife).
## No colony.families (or no such methods) -> the player is never a destination and gets nobody.
##
## Multiplayer (lane MP-WORLD, net/MP_CONTRACT.md): step / advance_to take every player colony, a list indexed by
## pid (pid order), or one colony (= pid 0, single player and the tests), or null. A group's destination
## `to` is a civ id (>= 0) or a player colony: dest_of(pid) = -1 - pid (pid 0 = -1 = PLAYER, so old saves and
## single player keep their group dicts). Each colony is a candidate by its own pull and range; the frontier
## draw goes to the colony that draws the most (ties: lower pid). Civ news is shared: a player colony is named
## by `player_names[pid]` (set by civs.gd in multiplayer), "your colony" when that is empty.

const CD = preload("res://sim/civs/civ_defs.gd")
const LC = preload("res://sim/civs/life_constants.gd")
const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")

const FOOD := 0
const GOODS := 1
const COM_NAMES := ["food", "goods"]
const PLAYER := -1               # destination id of player 0's colony (= dest_of(0))
const AT_ROAD := -(1 << 40)       # _best_dest's `at`: the group stands at no civ (was -2, which is now pid 1)
const NOWHERE := 1 << 60

var seed := 0
var civ := {}                    # civ id -> state (see _new_state)
var ids: Array = []              # civ ids, sorted
var groups: Array = []           # migrant groups on the road, sorted by (arrive, gid)
var news: Array = []             # [tick, civ id, kind, text], newest last
var next_due := 0                # earliest tick with work (a civ's day or an arrival); sim.gd compares
var steps := 0                   # civ-days run (tests, bench)
var trades := 0                  # caravans that moved something
var player_names: Array = []     # MP-WORLD: pid -> the player's civ name for shared news ("" = "your colony"); never saved
var _cols: Array = []            # MP-WORLD: pid -> colony (or null) for the step running now; never saved
var _one: Array = [null]         # the single-colony call shape, without an allocation per step
var _front_pid := 0              # MP-WORLD: the colony _frontier_leave found drawing the most today
var player_received := 0         # people the player's families accepted
var event_counts := {}           # kind -> events since this object was made (stats, soaks; not saved)
var player_trades := 0           # player_trade calls since this object was made (tests; not saved)
var rain_override := -1          # tests only: force every region's rain (%); -1 = weather
var rain_civ := {}               # tests only: civ id -> forced rain (%) over that civ
var frontier := true             # tests only: false = no frontier draw to the player (isolates the crisis rules)
var _gid := 0
var _elder_days := LC.elder_mean_days()
var bans := {}                   # a * 64 + b: these two do not trade (sim/civs/diplo.gd sets it, both ways; derived)
var _near := {}                  # id -> [[other id, dist]] within TRADE_RANGE, nearest TRADE_PARTNERS
var _mig := {}                   # id -> [[other id, dist]] within MIGRATION_RANGE, nearest MIGRATION_DESTS
var _ring: Array = []            # civ ids in the order of their next day (a fixed cycle: O(1) per tick)
var _ri := 0

## One civ's macro state (typed fields: a civ's day reads hundreds of them; members beat dictionary keys).
## People in pm (x1000), food in milli-rations, goods in milli-units, wealth in milli-coins.
class CS extends RefCounted:
	var id := 0
	var name := ""
	var x := 0
	var y := 0
	var tech0 := 0
	var steps_at: Array = []     # ticks of later tech tiers
	var room0 := 1               # people its homes and land hold at the starting tech
	var fert := 100              # land: food %
	var mat := 100               # land: materials %
	var alive := true
	var next := 0                # tick of its next day
	var tech := 0
	var ch := 0                  # children, adults, elders (pm)
	var ad := 0
	var el := 0
	var away := 0                # war-l1: adults out with a host (pm): they eat and count as people, but do no work
	var food := 0
	var goods := 0
	var wealth := 0
	var stab := 70               # stability 0..100
	var farm := 75               # % of the workforce on food
	var need := 0                # food eaten a day
	var gneed := 0               # goods used a day
	var prod := 0                # today's harvest
	var gprod := 0
	var short := 0               # food missing today (famine)
	var gshort := 0
	var imp := 0                 # imports today (value)
	var imp_avg := 0
	var partner := -1            # main trade partner of the last deal
	var deal: Array = []         # [tick, partner, com, 0 bought / 1 sold, value, 1 coin / 0 barter]
	var crash_t := -(1 << 60)
	var bad_t := -(1 << 60)
	var bad_cause := ""
	var famine_days := 0
	var famine_cause := ""
	var emig_acc := 0
	var emig_reason := ""
	var peak := 0                # highest population its buildings still show (pm)
	var size := -1
	var born := 0                # totals (pm): births, deaths, of them starved, emigrated, immigrated,
	var died := 0                #   came back home, children grown up, adults grown old, old-age deaths
	var starved := 0
	var emig := 0
	var immig := 0
	var returned := 0
	var grown := 0
	var aged := 0
	var old_deaths := 0
	var fell_t := -1
	var fell_cause := ""
	var mood := "steady"
	var cause := "Steady"
	var events: Array = []       # [tick, kind, text], newest last

# --- Setup ------------------------------------------------------------------------------------

## Register a civ before finish(). info: {name, x, y (capital tile), tech0, tech_steps (ticks), room
## (people its homes and land hold at its starting tech), pop (people now), fert, mat (land %, 100 =
## average: food and materials)}.
func add_civ(id: int, info: Dictionary) -> void:
	var pop := maxi(1, int(info.pop)) * 1000
	var c := CS.new()
	c.id = id
	c.name = String(info.name)
	c.x = int(info.x)
	c.y = int(info.y)
	c.tech0 = int(info.tech0)
	for v in info.tech_steps:
		c.steps_at.append(int(v))
	c.room0 = maxi(1, int(info.room))
	c.fert = int(info.fert)
	c.mat = int(info.mat)
	c.ch = pop * 30 / 100
	c.ad = pop * 55 / 100
	c.el = pop - c.ch - c.ad
	c.wealth = pop * (1 + c.tech0)
	c.peak = pop
	civ[id] = c
	c.tech = c.tech0
	var need := _food_need(c)
	c.need = need
	c.gneed = _goods_need(c)
	c.food = need * int(CD.FOOD_TARGET_DAYS[0])
	c.goods = _goods_need(c) * CD.GOODS_TARGET_DAYS
	c.size = _size_of(c)

## After every add_civ: sorted ids, trade neighbours, each civ's first step at or after `now`.
func finish(p_seed: int, now: int) -> void:
	seed = p_seed
	ids = civ.keys()
	ids.sort()
	neighbours()
	var n := ids.size()
	for i in n:
		var c: CS = civ[ids[i]]
		if c.next <= 0:
			var ph := (CD.LIFE_PHASE0 + i * LC.DAY_TICKS / maxi(1, n)) % LC.DAY_TICKS
			var day0 := now - posmod(now, LC.DAY_TICKS)
			c.next = day0 + ph if day0 + ph >= now else day0 + ph + LC.DAY_TICKS
	_build_ring()

## Who trades with whom and where people go. Again when a capital moved (civs.gd resettle).
func neighbours() -> void:
	_near.clear()
	_mig.clear()
	for a in ids:
		var l := _within(civ[a].x, civ[a].y, maxi(CD.TRADE_RANGE, CD.MIGRATION_RANGE), a)
		var tl: Array = []
		var ml: Array = []
		for e in l:
			if int(e[1]) <= CD.TRADE_RANGE and tl.size() < CD.TRADE_PARTNERS:
				tl.append(e)
			if int(e[1]) <= CD.MIGRATION_RANGE and ml.size() < CD.MIGRATION_DESTS:
				ml.append(e)
		_near[a] = tl
		_mig[a] = ml

## Civs within `r` tiles of (x, y), except `skip`: [[id, dist]] sorted (dist, id).
func _within(x: int, y: int, r: int, skip: int) -> Array:
	var l: Array = []
	for b in ids:
		if b == skip:
			continue
		var d := dist(x, y, civ[b].x, civ[b].y)
		if d <= r:
			l.append([b, d])
	l.sort_custom(func(p, q): return p[1] < q[1] or (p[1] == q[1] and p[0] < q[0]))
	return l

func _build_ring() -> void:
	_ring = ids.duplicate()
	_ring.sort_custom(func(a, b): return civ[a].next < civ[b].next or (civ[a].next == civ[b].next and a < b))
	_ri = 0
	_update_due()

static func dist(ax: int, ay: int, bx: int, by: int) -> int:
	var dx := Defs.wrap_dx(ax, bx)
	var dy := ay - by
	var s := dx * dx + dy * dy
	var r := int(sqrt(float(s)))
	while r * r > s:
		r -= 1
	while (r + 1) * (r + 1) <= s:
		r += 1
	return r

# --- Ticking ----------------------------------------------------------------------------------

## Called by the sim when tick >= next_due (calling it on any other tick is harmless). colonies = every
## player colony (Array indexed by pid), or one colony (pid 0: the player's colony, or a test stub with `home`
## and optionally `families`); null = no player.
func step(tick: int, colonies) -> void:
	if tick < next_due:
		return
	_set_cols(colonies)
	while not groups.is_empty() and int(groups[0].arrive) <= tick:
		_arrive(groups.pop_front(), tick)
	var n := _ring.size()
	for k in n:                  # the ring is in day order: only its head can be due
		var c: CS = civ[_ring[_ri]]
		if c.next > tick:
			break
		_day(c, tick)
		c.next += LC.DAY_TICKS
		if c.next <= tick:
			c.next = tick + LC.DAY_TICKS
		_ri = (_ri + 1) % n
	_update_due()
	_one[0] = null               # no colony held between steps (colony -> civs -> life -> colony would be a cycle)
	_cols = _one

## Run every due step up to and including `tick` (tests, soaks): the same steps, in the same order,
## as calling step() on every tick.
func advance_to(tick: int, colonies) -> void:
	while next_due <= tick:
		step(next_due, colonies)

func _set_cols(colonies) -> void:
	if colonies is Array:
		_cols = colonies
	else:
		_one[0] = colonies
		_cols = _one

## A player colony's destination id (pid 0 = PLAYER = -1) and back (-1 = a civ id, not a player).
static func dest_of(pid: int) -> int:
	return -1 - pid

static func pid_of_dest(to: int) -> int:
	return -1 - to if to < 0 else -1

## The colony of destination `to` (< 0) in the step running now, or null.
func _col_of(to: int):
	var pid := -1 - to
	return _cols[pid] if pid >= 0 and pid < _cols.size() else null

## How shared civ news names a destination.
func _dest_name(to: int) -> String:
	if to >= 0:
		return String(civ[to].name)
	var pid := -1 - to
	if pid < player_names.size() and String(player_names[pid]) != "":
		return String(player_names[pid])
	return "your colony"

func _update_due() -> void:
	var due := NOWHERE
	if not _ring.is_empty():
		due = civ[_ring[_ri]].next
	if not groups.is_empty():
		due = mini(due, int(groups[0].arrive))
	next_due = due

# --- One civ's day ----------------------------------------------------------------------------

func _day(c: CS, t: int) -> void:
	steps += 1
	if not c.alive:
		c.peak = maxi(0, c.peak - c.peak / CD.RUIN_FADE_DAYS)   # ruins crumble (view)
		return
	# 1 tech, season, weather
	# a new tier comes on its schedule (CivGen tech steps) once there are enough people to carry it
	var tech := c.tech
	var k := tech - c.tech0
	if tech < CD.TECH_MAX and k < c.steps_at.size() and t >= int(c.steps_at[k]) and _pop(c) >= int(CD.TECH_POP[tech + 1]) * 1000:
		tech += 1
		c.tech = tech
		_event(c, t, "tech", "%s became a kingdom" % c.name if tech == 3 else "%s reached %s" % [c.name, ["the stone age", "early farming", "the iron age", "", "early industry"][tech]])
	var season := LC.season_of(t)
	var rain := int(rain_civ[c.id]) if rain_civ.has(c.id) else rain_pct(t, c.x, c.y)
	var rain_eff := 100 - (100 - rain) * int(CD.DROUGHT_SENS[tech]) / 100 if rain < 100 else 100 + (rain - 100) / CD.WET_GAIN_DIV
	var pop := _pop(c)
	var room := _room(c) * 1000
	# 2 labour
	var need := _food_need(c)
	var gneed := _goods_need(c)
	var workers := c.ad + c.el * LC.ELDER_WORK_PCT / 100
	var y_avg := maxi(1, int(CD.TECH_YIELD[tech]) * c.fert / 100)
	var target := need * int(CD.FOOD_TARGET_DAYS[season])
	var want := need + (target - c.food) / 3
	var share := CD.FARM_SHARE_MAX
	if workers > 0:
		share = clampi(want * 100 / y_avg * 100 / maxi(1, workers), CD.FARM_SHARE_MIN, CD.FARM_SHARE_MAX)
	c.farm = clampi(share, c.farm - CD.FARM_SHARE_STEP, c.farm + CD.FARM_SHARE_STEP)
	var farmers := workers * c.farm / 100
	# 3 harvest and crafts
	var land := room * CD.LAND_WORKERS_PCT / 100
	var eff := farmers if farmers <= land else land + (farmers - land) * CD.CROWD_YIELD_PCT / 100
	var normal := eff * int(CD.TECH_YIELD[tech]) / 100 * c.fert / 100 * int(CD.SEASON_FOOD_PCT[season]) / 100
	var prod := normal * rain_eff / 100
	var gprod := (workers - farmers) * int(CD.GOODS_YIELD[tech]) / 100 * c.mat / 100
	if season != 3 and rain_eff <= CD.BAD_HARVEST_RAIN_EFF and t - c.bad_t >= LC.DAY_TICKS * LC.DAYS_PER_SEASON:
		c.bad_t = t
		c.bad_cause = "the %s rains failed%s" % [LC.SEASON_NAMES[season], " on poor land" if c.fert < 80 else ""]
		_event(c, t, "harvest", "Bad harvest in %s: %s (%d%% of a normal crop)" % [c.name, c.bad_cause, rain_eff])
	c.food = c.food + prod - need
	c.goods = c.goods + gprod - gneed
	c.need = need
	c.gneed = gneed
	c.prod = prod
	c.gprod = gprod
	c.wealth = c.wealth + gprod * int(CD.BASE_PRICE[GOODS]) / 100 * CD.WEALTH_SHARE_PCT / 100
	c.wealth = c.wealth - c.wealth * CD.WEALTH_UPKEEP_PERMILLE / 1000
	# 4 trade (buyer-led)
	c.imp = 0
	_trade(c, t, season)
	_check_crash(c, t)
	# 5 hunger
	var short := 0
	if c.food < 0:
		short = -c.food
		c.food = 0
	var gshort := 0
	if c.goods < 0:
		gshort = -c.goods
		c.goods = 0
	c.short = short
	c.gshort = gshort
	c.food = mini(c.food, need * int(CD.STORE_DAYS[tech]))
	c.goods = mini(c.goods, gneed * CD.GOODS_STORE_DAYS)
	var fam_ch := 0
	var fam_ad := 0
	var fam_el := 0
	if short > 0:
		var unmet := mini(1000, short * 1000 / maxi(1, need))   # permille of the food missing today
		fam_ad = c.ad * unmet / 1000 * CD.FAMINE_DEATH_PCT / 100
		fam_ch = c.ch * unmet / 1000 * CD.FAMINE_DEATH_PCT * 2 / 100
		fam_el = c.el * unmet / 1000 * CD.FAMINE_DEATH_PCT * 2 / 100
		if c.famine_days == 0:
			c.famine_cause = _famine_cause(c, t, season, farmers > land)
			_event(c, t, "famine", "Famine in %s: %s" % [c.name, c.famine_cause])
		c.famine_days = c.famine_days + 1
	elif c.famine_days > 0:
		_event(c, t, "famine_end", "The famine in %s is over after %d days" % [c.name, c.famine_days])
		c.famine_days = 0
	# 6 births, ageing, deaths
	var stock_f := 0 if short > 0 else mini(100, 40 + c.food * 60 / maxi(1, target))
	var room_f := clampi((room - pop) * 200 / maxi(1, room), 0, 100)
	# couples ~ adults / 2; the bands have no per-person ages: flows are band / days-in-band, and elders die
	# at elders / LC.elder_mean_days() (the mean of the shared old-age hazard, ~25 days)
	var births := c.ad / 2 * LC.BIRTHS_PER_100_COUPLES_YEAR / 100 / LC.YEAR_DAYS * stock_f / 100 * room_f / 100 * (50 + c.stab / 2) / 100
	var grow := c.ch / LC.ADULT_AGE_DAYS
	var old := c.ad / (LC.ELDER_AGE_DAYS - LC.ADULT_AGE_DAYS)
	var die_old := c.el / _elder_days
	var die_ch := c.ch * LC.CHILD_DEATHS_PER_100_YEAR / 100 / LC.YEAR_DAYS
	var die_ad := c.ad * LC.ADULT_DEATHS_PER_100_YEAR / 100 / LC.YEAR_DAYS
	var ch := maxi(0, c.ch + births - grow - die_ch - fam_ch)
	var ad := maxi(0, c.ad + grow - old - die_ad - fam_ad)
	var el := maxi(0, c.el + old - die_old - fam_el)
	c.grown += grow
	c.aged += old
	c.old_deaths += die_old
	c.born = c.born + births
	c.died = c.died + (c.ch + c.ad + c.el + births) - (ch + ad + el)
	c.starved = c.starved + fam_ch + fam_ad + fam_el
	c.ch = ch
	c.ad = ad
	c.el = el
	pop = ch + ad + el + c.away
	# 7 stability
	var tgt := 55 + mini(c.food * 10 / maxi(1, need), 60) * 4 / 10
	if gshort > 0:
		tgt -= 12
	elif c.goods >= gneed * 2:
		tgt += 8
	if short > 0:
		tgt -= 40 + mini(c.famine_days * 3, 20)
	if pop > room:
		tgt -= mini(30, (pop - room) * 100 / maxi(1, room))
	if t - c.crash_t < CD.CRASH_DAYS * LC.DAY_TICKS:
		tgt -= 20
	tgt += mini(8, c.wealth / maxi(1, pop))
	tgt = clampi(tgt, 0, 100)
	c.stab = c.stab + (tgt - c.stab) / 4 if tgt < c.stab else c.stab + (tgt - c.stab + 3) / 4
	# 9 collapse (before 8: the last people all leave)
	if pop < CD.COLLAPSE_POP * 1000:
		_collapse(c, t)
		return
	# 8 push
	var reason := ""
	var leave := 0
	if short > 0:
		reason = "famine"
		leave = pop * int(CD.EMIG_PERMILLE.famine) / 1000
	elif pop > room * CD.CROWD_PCT / 100:
		reason = "overcrowding"          # no land or homes for the young: they look for room elsewhere
		leave = (pop - room * CD.CROWD_PCT / 100) * CD.CROWD_LEAVE_PCT / 100
	elif t - c.crash_t < CD.CRASH_DAYS * LC.DAY_TICKS:
		reason = "crash"
		leave = pop * int(CD.EMIG_PERMILLE.crash) / 1000
	elif c.stab < 25:
		reason = "unrest"
		leave = pop * int(CD.EMIG_PERMILLE.unrest) / 1000
	else:
		leave = _frontier_leave(c)
		if leave > 0:
			reason = "opportunity"       # no trouble at home: young adults drawn to a player's thriving colony
	if reason == "":
		c.emig_acc /= 2                  # the push has passed: most of those ready to go stay
	else:
		c.emig_acc = c.emig_acc + leave
		c.emig_reason = reason
		if c.emig_acc >= CD.MIN_GROUP * 1000:
			if reason == "opportunity":
				_frontier(c, t)
			else:
				_emigrate(c, t, c.emig_acc, reason)
	# view: peak (abandoned buildings fade), size tier changes
	pop = _pop(c)
	c.peak = maxi(pop, c.peak - c.peak / CD.RUIN_FADE_DAYS)
	var sz := _size_of(c)
	if sz != c.size:
		if sz > c.size:
			_event(c, t, "growth", "%s grew into a %s (%d people)" % [c.name, CD.SIZE_NAMES[sz], pop / 1000])
		else:
			_event(c, t, "decline", "%s shrank to a %s (%d people): %s" % [c.name, CD.SIZE_NAMES[sz], pop / 1000, _trouble(c, t)])
		c.size = sz
	_mood(c, t)

func _famine_cause(c: CS, t: int, season: int, crowded: bool) -> String:
	if t - c.bad_t <= LC.DAY_TICKS * (LC.DAYS_PER_SEASON + 3):
		return "the harvest failed after %s" % c.bad_cause
	if t - c.crash_t < CD.CRASH_DAYS * LC.DAY_TICKS and c.partner >= 0:
		return "food from %s stopped coming" % civ[c.partner].name
	if crowded:
		return "more mouths than the land can feed"
	if season == 3:
		return "the winter stores ran out"
	return "the fields could not feed everyone"

## The main trouble right now (decline, unrest, mood lines).
func _trouble(c: CS, t: int) -> String:
	if c.short > 0:
		return String(c.famine_cause)
	if t - c.crash_t < CD.CRASH_DAYS * LC.DAY_TICKS and c.partner >= 0:
		return "trade with %s stopped" % civ[c.partner].name
	if _pop(c) > _room(c) * 1000:
		return "more people than homes and land"
	if c.gshort > 0:
		return "short of tools and cloth"
	if c.emig_acc > 0 or c.stab < 30:
		return "people are leaving"
	return "hard times"

func _mood(c: CS, t: int) -> void:
	var need := maxi(1, c.need)
	var days := c.food * 10 / need
	if c.short > 0:
		c.mood = "starving"
		c.cause = "Starving: %s" % c.famine_cause
	elif t - c.crash_t < CD.CRASH_DAYS * LC.DAY_TICKS:
		c.mood = "struggling"
		c.cause = "Struggling: %s" % _trouble(c, t)
	elif _pop(c) > _room(c) * 1000:
		c.mood = "crowded"
		c.cause = "Crowded: more people than homes and land"
	elif c.stab < 30:
		c.mood = "restless"
		c.cause = "Restless: %s" % _trouble(c, t)
	elif days < 10:
		c.mood = "hungry"
		c.cause = "Hungry: stores low%s" % (" after %s" % c.bad_cause if t - c.bad_t <= LC.DAY_TICKS * 6 else (" in winter" if LC.season_of(t) == 3 else ""))
	elif c.stab >= 65 and days >= 30:
		c.mood = "thriving"
		var deal: Array = c.deal
		if not deal.is_empty() and t - int(deal[0]) <= LC.DAY_TICKS * 3:
			c.cause = "Thriving: full granaries, %s %s %s %s" % ["buying" if int(deal[3]) == 0 else "selling", COM_NAMES[int(deal[2])], "from" if int(deal[3]) == 0 else "to", civ[int(deal[1])].name]
		else:
			c.cause = "Thriving: full granaries"
	else:
		c.mood = "steady"
		c.cause = "Steady: getting by"

# --- Trade ------------------------------------------------------------------------------------

## Buy what is short (below the seasonal target) from the nearest partners with a surplus.
func _trade(c: CS, t: int, season: int) -> void:
	var fdays: int = CD.FOOD_TARGET_DAYS[season]
	var wf := c.need * fdays - c.food
	var wg := c.gneed * CD.GOODS_TARGET_DAYS - c.goods
	if wf <= 0 and wg <= 0:
		return
	for e in _near[c.id]:
		var p: CS = civ[e[0]]
		if not p.alive or (not bans.is_empty() and bans.has(c.id * 64 + p.id)):
			continue
		if wf > 0 and p.food > p.need * fdays:          # inline surplus checks: a call only for a real deal
			wf -= _deal(c, p, FOOD, wf, e[1], t, season)
		if wg > 0 and p.goods > p.gneed * CD.GOODS_TARGET_DAYS:
			wg -= _deal(c, p, GOODS, wg, e[1], t, season)
		if wf <= 0 and wg <= 0:
			break

## One caravan: buyer b gets up to `want` of `com` from seller s. Returns what arrived.
func _deal(b: CS, s: CS, com: int, want: int, d: int, t: int, season: int) -> int:
	var sur := _stock(s, com) - _target(s, com, season)
	if sur <= 0:
		return 0
	var loss := mini(40, d / CD.TRADE_LOSS_TILES)
	var price := (price_of(b, com, season) + price_of(s, com, season)) / 2     # coins per 100 units
	var ship := mini(sur, want * 100 / (100 - loss) + 1)
	var money := b.tech >= CD.MONEY_TECH and s.tech >= CD.MONEY_TECH
	var other := 1 - com
	var oprice := (price_of(b, other, season) + price_of(s, other, season)) / 2
	var pay := 0
	if money and b.wealth * 100 / maxi(1, price) <= 0:
		money = false                    # no coin left: fall back to barter
	if money:
		ship = mini(ship, b.wealth * 100 / maxi(1, price))
	else:
		var spare := _stock(b, other) - _target(b, other, season)          # barter: the buyer's own surplus
		var can := mini(spare, _cap(s, other) - _stock(s, other))           # ... that the seller can store
		if can <= 0:
			return 0
		ship = mini(ship, can * oprice / maxi(1, price))
	if ship <= 0:
		return 0
	var got := ship * (100 - loss) / 100
	_add(s, com, -ship)
	_add(b, com, got)
	if money:
		pay = ship * price / 100
		b.wealth = b.wealth - pay
		s.wealth = s.wealth + pay
	else:
		var give := ship * price / maxi(1, oprice)
		_add(b, other, -give)
		_add(s, other, give * (100 - loss) / 100)
	var value := got * price / 100
	b.imp = b.imp + value
	if b.deal.is_empty() or int(b.deal[0]) != t or value >= int(b.deal[4]):
		b.deal = [t, s.id, com, 0, value, 1 if money else 0]
		b.partner = s.id
	s.deal = [t, b.id, com, 1, value, 1 if money else 0]
	trades += 1
	return got

static func _stock(c: CS, com: int) -> int:
	return c.food if com == FOOD else c.goods

static func _add(c: CS, com: int, v: int) -> void:
	if com == FOOD:
		c.food += v
	else:
		c.goods += v

func _target(c: CS, com: int, season: int) -> int:
	return c.need * int(CD.FOOD_TARGET_DAYS[season]) if com == FOOD else c.gneed * CD.GOODS_TARGET_DAYS

func _cap(c: CS, com: int) -> int:
	return c.need * int(CD.STORE_DAYS[c.tech]) if com == FOOD else c.gneed * CD.GOODS_STORE_DAYS

## Coins per 100 units of `com` at civ c: BASE_PRICE at its target stock, up to PRICE_MAX_PCT when it
## has none, down to PRICE_MIN_PCT when it holds 2.5x the target.
func price_of(c: CS, com: int, season: int = -1) -> int:
	var base: int = CD.BASE_PRICE[com]
	if not c.alive:
		return base
	var s := season if season >= 0 else 0
	var tgt := maxi(1, _target(c, com, s))
	var stock := maxi(_stock(c, com), tgt * 100 / CD.PRICE_MAX_PCT)
	return clampi(base * tgt / maxi(1, stock), base * CD.PRICE_MIN_PCT / 100, base * CD.PRICE_MAX_PCT / 100)

## Trade dependence lost: imports that fed the civ fell away and it is short.
func _check_crash(c: CS, t: int) -> void:
	var dep := c.imp_avg * 100 >= c.need * int(CD.BASE_PRICE[FOOD]) / 100 * CD.CRASH_DEP_PCT
	var lacking := c.food < c.need or c.goods < c.gneed
	if dep and lacking and c.imp * 4 < c.imp_avg and t - c.crash_t >= CD.CRASH_DAYS * LC.DAY_TICKS:
		c.crash_t = t
		c.stab = maxi(0, c.stab - 15)
		var why := "no one had a surplus to sell"
		if c.partner >= 0:
			var p: CS = civ[c.partner]
			why = "%s %s" % [p.name, "has fallen" if not p.alive else ("is starving" if p.short > 0 else "had no surplus to spare")]
		_event(c, t, "crash", "Crash in %s: its imports stopped (%s)" % [c.name, why])
	c.imp_avg = c.imp_avg + (c.imp - c.imp_avg) / 4

# --- Migration --------------------------------------------------------------------------------

## How much a civ draws migrants (0..100): food in store, free room, calm. Famine quarters it.
func pull_of(c: CS) -> int:
	if not c.alive:
		return 0
	var room := _room(c) * 1000
	var p := mini(40, c.food * 40 / maxi(1, c.need * 3))
	p += clampi((room - _pop(c)) * 120 / maxi(1, room), 0, 30)
	p += c.stab * 30 / 100
	if c.short > 0:
		p /= 4
	return clampi(p, 0, 100)

func _emigrate(c: CS, t: int, amount: int, reason: String) -> void:
	var pop := _pop(c)
	if pop <= 0:
		return
	amount = mini(amount, pop)
	var ad := c.ad * amount / pop / 1000
	var ch := c.ch * amount / pop / 1000
	var el := c.el * amount / pop / 1000
	if ad + ch + el <= 0 or (ad + ch + el < CD.MIN_GROUP and reason != "collapse"):
		return
	var d := _best_dest(c.x, c.y, c.id, [c.id], pull_of(c) if reason != "collapse" else 0, c.id)
	if d.is_empty():
		if reason == "collapse":
			c.emig = c.emig + (ad + ch + el) * 1000
			_event(c, t, "scattered", "%d people of fallen %s scattered: nowhere would take them" % [ad + ch + el, c.name])
		return            # nowhere better: they stay (and keep gathering)
	c.ad = c.ad - ad * 1000
	c.ch = c.ch - ch * 1000
	c.el = c.el - el * 1000
	c.emig_acc = maxi(0, c.emig_acc - (ad + ch + el) * 1000)
	c.emig = c.emig + (ad + ch + el) * 1000
	var to: int = d[0]
	var dest_name := _dest_name(to)
	_event(c, t, "emigrants", "%d people left %s for %s: %s" % [ad + ch + el, c.name, dest_name, reason if reason != "famine" else String(c.famine_cause)])
	_launch({"from": c.id, "to": to, "adults": ad, "children": ch, "elders": el, "reason": reason,
		"x": c.x, "y": c.y, "tried": [c.id, to], "home": false}, t, int(d[1]))

## Frontier (lane civlife): pm of adults a day drawn to a player's colony from a civ with no trouble of its own:
## FRONTIER_PER_10K per 10,000 adults at pull 100 next door, linear to 0 at FRONTIER_MIN_PULL and at
## PLAYER_MIGRATION_RANGE. 0 without families, out of range, or at a low pull (hungry: quartered; closed: 0).
## MP-WORLD: the sum over every player colony (pid order); _front_pid = the one drawing the most (ties: lower pid).
## colony: one colony only (tests); null = every colony in _cols.
func _frontier_leave(c: CS, colony = null) -> int:
	if not frontier:
		return 0
	if colony != null:
		return _frontier_draw(c, colony)
	var total := 0
	var best := 0
	_front_pid = 0
	for pid in _cols.size():
		var v := _frontier_draw(c, _cols[pid])
		total += v
		if v > best:
			best = v
			_front_pid = pid
	return total

func _frontier_draw(c: CS, colony) -> int:
	var fam = _families(colony)
	if fam == null:
		return 0
	var home: Vector2i = colony.home
	var d := dist(c.x, c.y, home.x, home.y)
	if d >= CD.PLAYER_MIGRATION_RANGE:
		return 0
	var pp := clampi(int(fam.pull_score()), 0, 100)
	if pp <= CD.FRONTIER_MIN_PULL:
		return 0
	var per_day := c.ad * CD.FRONTIER_PER_10K / 10000 * (pp - CD.FRONTIER_MIN_PULL) / (100 - CD.FRONTIER_MIN_PULL)
	return per_day * (CD.PLAYER_MIGRATION_RANGE - d) / CD.PLAYER_MIGRATION_RANGE

## Frontier group: the gathered adults (MIN_GROUP+) walk to the colony drawing the most today (_front_pid; nowhere
## else; refused, home).
func _frontier(c: CS, t: int) -> void:
	var n := mini(mini(c.emig_acc, c.ad) / 1000, CD.FRONTIER_GROUP_MAX)
	var to := dest_of(_front_pid)
	var colony = _col_of(to)
	if n < CD.MIN_GROUP or _families(colony) == null:
		return
	var home: Vector2i = colony.home
	c.ad = c.ad - n * 1000
	c.emig_acc = maxi(0, c.emig_acc - n * 1000)
	c.emig = c.emig + n * 1000
	_event(c, t, "emigrants", "%d people left %s for %s: looking for land and work" % [n, c.name, _dest_name(to)])
	_launch({"from": c.id, "to": to, "adults": n, "children": 0, "elders": 0, "reason": "opportunity",
		"x": c.x, "y": c.y, "tried": [c.id, to], "home": false}, t, dist(c.x, c.y, home.x, home.y))

## [dest id (dest_of(pid) = a player colony), distance] with the best pull from (x, y), or []. Candidates:
## every player colony (pid order) within PLAYER_MIGRATION_RANGE of the group's home civ when it has families,
## then living civs in MIGRATION_RANGE; none in `tried`. Pull >= MIN_PULL and >= home_pull + PULL_MARGIN.
## Ties: shorter walk, then the earlier candidate (players before civs, lower pid first). `at` = the civ the
## group stands at, AT_ROAD = none.
func _best_dest(x: int, y: int, from_id: int, tried: Array, home_pull: int, at: int) -> Array:
	var best: Array = []
	var best_p := maxi(CD.MIN_PULL, home_pull + CD.PULL_MARGIN) - 1
	for pid in _cols.size():
		var colony = _cols[pid]
		var fam = _families(colony)
		var to := dest_of(pid)
		if fam == null or tried.has(to):
			continue
		var home: Vector2i = colony.home
		var src: CS = civ[from_id]
		if dist(src.x, src.y, home.x, home.y) <= CD.PLAYER_MIGRATION_RANGE:
			var pp := clampi(int(fam.pull_score()), 0, 100)
			var dd := dist(x, y, home.x, home.y)
			if pp > best_p or (pp == best_p and not best.is_empty() and dd < int(best[1])):
				best = [to, dd]
				best_p = pp
	var cands: Array = _mig[at] if at >= 0 else _within(x, y, CD.MIGRATION_RANGE, AT_ROAD).slice(0, CD.MIGRATION_DESTS)
	for e in cands:
		var id: int = e[0]
		if tried.has(id):
			continue
		var o: CS = civ[id]
		if not o.alive:
			continue
		var d: int = e[1]
		var p := pull_of(o)
		if p > best_p or (p == best_p and not best.is_empty() and d < int(best[1])):
			best = [id, d]
			best_p = p
	return best

static func _families(colony):
	if colony == null:
		return null
	var fam = colony.get("families")
	if fam == null or not fam.has_method("pull_score") or not fam.has_method("accept_migrants"):
		return null
	return fam

func _launch(g: Dictionary, t: int, d: int) -> void:
	if not g.has("gid"):
		_gid += 1
		g["gid"] = _gid
	g["arrive"] = t + maxi(1, d * LC.DAY_TICKS / CD.MIGRANT_TILES_PER_DAY)
	var i := groups.bsearch_custom(g, func(a, b): return int(a.arrive) < b.arrive or (int(a.arrive) == b.arrive and int(a.gid) < b.gid))
	groups.insert(i, g)
	next_due = mini(next_due, int(g.arrive))

func _arrive(g: Dictionary, t: int) -> void:
	var n := int(g.adults) + int(g.children) + int(g.elders)
	var to := int(g.to)
	var acc := 0
	if bool(g.home):
		var h: CS = civ[int(g.from)]
		if h.alive:
			_join(h, g, n)
			h.returned = h.returned + n * 1000
			return
		_event(h, t, "scattered", "%d people walked home to fallen %s and scattered" % [n, h.name])
		return
	var colony = _col_of(to) if to < 0 else null
	if to < 0:
		var fam = _families(colony)
		if fam != null:
			acc = clampi(int(fam.accept_migrants({"from": int(g.from), "adults": int(g.adults),
				"children": int(g.children), "elders": int(g.elders), "reason": String(g.reason)})), 0, n)
			player_received += acc
	else:
		var d: CS = civ[to]
		if d.alive and d.short == 0:
			acc = mini(n, maxi(0, _room(d) * 1000 - _pop(d)) / 1000)
	var part := _split(g, acc)
	if acc > 0 and to >= 0:
		var d2: CS = civ[to]
		d2.ad = d2.ad + int(part[0]) * 1000
		d2.ch = d2.ch + int(part[1]) * 1000
		d2.el = d2.el + int(part[2]) * 1000
		d2.immig = d2.immig + acc * 1000
		_event(d2, t, "immigrants", "%d people from %s settled in %s (%s)" % [acc, civ[int(g.from)].name, d2.name, g.reason])
	g.adults = int(g.adults) - int(part[0])
	g.children = int(g.children) - int(part[1])
	g.elders = int(g.elders) - int(part[2])
	var left := n - acc
	if left <= 0:
		return
	# refused: the next best, else home
	var here := Vector2i(int(g.x), int(g.y))
	if to < 0 and colony != null:
		here = colony.home
	elif to >= 0:
		here = Vector2i(int(civ[to].x), int(civ[to].y))
	g.x = here.x
	g.y = here.y
	var tried: Array = g.tried
	var nd: Array = []
	if tried.size() <= CD.MAX_TRIES and String(g.reason) != "opportunity":   # frontier people came for you only
		nd = _best_dest(here.x, here.y, int(g.from), tried, 0, to if to >= 0 else AT_ROAD)
	if not nd.is_empty():
		g.to = int(nd[0])
		tried.append(int(nd[0]))
		_launch(g, t, int(nd[1]))
		return
	var h2: CS = civ[int(g.from)]
	g.home = true
	g.to = int(g.from)
	_launch(g, t, dist(here.x, here.y, h2.x, h2.y))

## [adults, children, elders] of a group's `acc` people (in proportion, remainder to adults first).
static func _split(g: Dictionary, acc: int) -> Array:
	var n := int(g.adults) + int(g.children) + int(g.elders)
	if acc <= 0 or n <= 0:
		return [0, 0, 0]
	if acc >= n:
		return [int(g.adults), int(g.children), int(g.elders)]
	var a := int(g.adults) * acc / n
	var c := int(g.children) * acc / n
	var e := int(g.elders) * acc / n
	var rest := acc - a - c - e
	var take := mini(rest, int(g.adults) - a)
	a += take
	rest -= take
	take = mini(rest, int(g.children) - c)
	c += take
	rest -= take
	e += mini(rest, int(g.elders) - e)
	return [a, c, e]

func _join(h: CS, g: Dictionary, _n: int) -> void:
	h.ad = h.ad + int(g.adults) * 1000
	h.ch = h.ch + int(g.children) * 1000
	h.el = h.el + int(g.elders) * 1000

## `_legacy` = the old colony argument (tests and tools pass null); ignored: the colonies are _cols (none between steps).
func _collapse(c: CS, t: int, _legacy = null) -> void:
	c.fell_t = t
	c.fell_cause = _trouble(c, t)
	_event(c, t, "collapse", "%s has fallen (%s); its settlements lie in ruins" % [c.name, c.fell_cause])
	_emigrate(c, t, _pop(c), "collapse")
	c.alive = false
	c.ch = 0
	c.ad = 0
	c.el = 0
	c.away = 0
	c.emig_acc = 0
	c.mood = "ruins"
	c.cause = "Ruins: fell in year %d (%s)" % [LC.year_of(t) + 1, c.fell_cause]

# --- State helpers ----------------------------------------------------------------------------

static func _pop(c: CS) -> int:
	return c.ch + c.ad + c.el + c.away

## People the civ's homes and land hold now (grows with tech gained since the start).
static func _room(c: CS) -> int:
	return c.room0 * (100 + CD.ROOM_PER_TECH_PCT * (c.tech - c.tech0)) / 100

static func _food_need(c: CS) -> int:
	return c.ad + c.away + c.el + c.ch * LC.CHILD_FOOD_PCT / 100

static func _goods_need(c: CS) -> int:
	return _pop(c) * int(CD.GOODS_NEED[c.tech]) / 100 + c.away * AWAY_GOODS / 100

## war-l1: soldiers. Out: grown-ups leave their work and take `arms` goods each. Back: both return. Dead: neither does.
const AWAY_GOODS := 20           # goods x100 a soldier away uses a day, over what everyone uses

func soldiers_out(id: int, n: int, arms: int) -> int:
	var c: CS = civ[id]
	n = maxi(0, mini(n, mini(c.ad / 1000, c.goods / (1000 * arms))))
	c.ad -= n * 1000
	c.away += n * 1000
	c.goods -= n * arms * 1000
	return n

func soldiers_back(id: int, n: int, arms: int) -> void:
	var c: CS = civ[id]
	n = mini(n, c.away / 1000)
	c.ad += n * 1000
	c.away -= n * 1000
	c.goods += n * arms * 1000

func soldiers_dead(id: int, n: int) -> void:
	var c: CS = civ[id]
	n = mini(n, c.away / 1000)
	c.away -= n * 1000
	c.died += n * 1000

static func _size_of(c: CS) -> int:
	var p := _pop(c) / 1000
	var s := 0
	for i in CD.SIZE_POP.size():
		if p >= int(CD.SIZE_POP[i]):
			s = i
	return s

## Rain (%) this season over the region holding (x, y): the weather, the one outside cause.
func rain_pct(t: int, x: int, y: int) -> int:
	if rain_override >= 0:
		return rain_override
	var season_n := LC.year_of(t) * 4 + LC.season_of(t)
	var h := WorldGen._ihash(posmod(x, Defs.WORLD_W) / CD.RAIN_CELL * 7919 + y / CD.RAIN_CELL, season_n, WorldGen._mix(seed, 977))
	var roll := h % 100
	for r in CD.RAIN_TABLE:
		if roll < int(r[0]):
			return int(r[1]) + (h / 100) % (int(r[2]) - int(r[1]) + 1)
	return 100

func _event(c: CS, t: int, kind: String, text: String) -> void:
	var ev: Array = c.events
	ev.append([t, kind, text])
	if ev.size() > CD.CIV_EVENTS_KEEP:
		ev.pop_front()
	event_counts[kind] = int(event_counts.get(kind, 0)) + 1
	news.append([t, c.id, kind, text])
	if news.size() > CD.NEWS_KEEP:
		news.pop_front()

# --- Player trade (lane trade's caravans; civs.player_trade wraps this) ------------------------

## The player's trade with civ `id` lands in its macro stocks: food_pm / goods_pm (pm of the civ's food /
## goods: + what it received from the player, - what it gave) and coin_mills (its wealth: + received, - paid).
## Each stock floors at 0; a 0 amount leaves its stock untouched. Integer only, no dice, no event, nothing
## else changes: the civ's next day (prices, hunger, its own trade) sees the new stocks. `_t` = the tick of
## the swap (kept in the signature for later bookkeeping). false = no such civ (nothing changed).
func player_trade(id: int, food_pm: int, goods_pm: int, coin_mills: int, _t: int) -> bool:
	if not civ.has(id):
		return false
	var c: CS = civ[id]
	if food_pm != 0:
		c.food = maxi(0, c.food + food_pm)
	if goods_pm != 0:
		c.goods = maxi(0, c.goods + goods_pm)
	if coin_mills != 0:
		c.wealth = maxi(0, c.wealth + coin_mills)
	player_trades += 1
	return true

# --- Read API (civs.gd wraps these) -----------------------------------------------------------

func pop_of(id: int) -> int:
	return _pop(civ[id]) / 1000 if civ.has(id) else 0

## Highest population (people) the civ's buildings still show: falls slowly after a decline (abandoned
## buildings) and after a fall (ruins crumble).
func peak_of(id: int) -> int:
	return int(civ[id].peak) / 1000 if civ.has(id) else 0

func alive(id: int) -> bool:
	return civ.has(id) and bool(civ[id].alive)

func summary(id: int, t: int) -> Dictionary:
	if not civ.has(id):
		return {}
	var c: CS = civ[id]
	var season := LC.season_of(t)
	var surplus: Array = []
	var shortage: Array = []
	for com in [FOOD, GOODS]:
		var stock := _stock(c, com)
		var tgt := _target(c, com, season)
		if c.alive and stock > tgt:
			surplus.append(COM_NAMES[com])
		elif c.alive and (stock < tgt or (com == FOOD and c.short > 0) or (com == GOODS and c.gshort > 0)):
			shortage.append(COM_NAMES[com])
	var evs: Array = []
	for e in c.events:
		evs.append({"tick": int(e[0]), "kind": String(e[1]), "text": String(e[2])})
	return {
		"id": id, "name": c.name, "alive": c.alive, "tech": c.tech,
		"pop": _pop(c) / 1000, "children": c.ch / 1000, "adults": (c.ad + c.away) / 1000, "elders": c.el / 1000,
		"room": _room(c), "food": c.food / 1000, "food_days": c.food * 10 / maxi(1, c.need) / 10,
		"goods": c.goods / 1000, "harvest": c.prod / 1000, "food_need": c.need / 1000,
		"surplus": surplus, "shortage": shortage, "wealth": c.wealth / 1000, "stability": c.stab,
		"mood": String(c.mood), "cause": String(c.cause), "pull": pull_of(c),
		"prices": {"food": price_of(c, FOOD, season), "goods": price_of(c, GOODS, season)},
		"money": c.tech >= CD.MONEY_TECH,
		"partner": c.partner, "events": evs,
		"born": c.born / 1000, "died": c.died / 1000, "starved": c.starved / 1000,
		"emigrated": c.emig / 1000, "immigrated": c.immig / 1000,
		"fell_tick": c.fell_t,
	}

# --- Save (inside civs.to_save()["life"]; optional: absent = start from the growth curve) ----------

const _INT_KEYS := ["next", "tech", "ch", "ad", "el", "food", "goods", "wealth", "stab", "farm", "need", "gneed",
	"prod", "gprod", "short", "gshort", "imp", "imp_avg", "partner", "crash_t", "bad_t", "famine_days",
	"emig_acc", "peak", "size", "born", "died", "starved", "emig", "immig", "returned", "grown", "aged", "old_deaths", "fell_t", "fert", "mat"]
const _STR_KEYS := ["bad_cause", "famine_cause", "emig_reason", "fell_cause", "mood", "cause"]

func to_save() -> Dictionary:
	var cl := {}
	for id in ids:
		var c: CS = civ[id]
		var o := {"alive": c.alive, "deal": (c.deal as Array).duplicate(), "events": (c.events as Array).duplicate(true)}
		for k in _INT_KEYS:
			o[k] = int(c.get(k))
		for k in _STR_KEYS:
			o[k] = String(c.get(k))
		if c.away != 0:
			o["away"] = c.away   # war-l1 (absent = nobody out)
		cl[str(id)] = o
	var gl: Array = []
	for g in groups:
		gl.append((g as Dictionary).duplicate(true))
	return {"v": 1, "civ": cl, "groups": gl, "news": news.duplicate(true), "gid": _gid, "steps": steps,
		"trades": trades, "player_received": player_received}

## Overlay saved state on civs registered by add_civ (same ids). false if `d` is not a life save.
func from_save(d) -> bool:
	if typeof(d) != TYPE_DICTIONARY or int(d.get("v", 0)) != 1:
		return false
	var cl: Dictionary = d.get("civ", {})
	for k in cl:
		var id := int(k)
		if not civ.has(id):
			continue
		var c: CS = civ[id]
		var o: Dictionary = cl[k]
		c.alive = bool(o.get("alive", true))
		c.away = int(o.get("away", 0))
		for key in _INT_KEYS:
			if o.has(key):
				c.set(key, int(o[key]))
		for key in _STR_KEYS:
			if o.has(key):
				c.set(key, String(o[key]))
		var deal: Array = []
		for v in o.get("deal", []):
			deal.append(int(v))
		c.deal = deal
		var ev: Array = []
		for e in o.get("events", []):
			ev.append([int(e[0]), String(e[1]), String(e[2])])
		c.events = ev
	groups.clear()
	for g in d.get("groups", []):
		var tried: Array = []
		for v in g.tried:
			tried.append(int(v))
		groups.append({"gid": int(g.gid), "from": int(g.from), "to": int(g.to), "adults": int(g.adults),
			"children": int(g.children), "elders": int(g.elders), "reason": String(g.reason), "x": int(g.x),
			"y": int(g.y), "tried": tried, "home": bool(g.home), "arrive": int(g.arrive)})
	news.clear()
	for e in d.get("news", []):
		news.append([int(e[0]), int(e[1]), String(e[2]), String(e[3])])
	_gid = int(d.get("gid", 0))
	steps = int(d.get("steps", 0))
	trades = int(d.get("trades", 0))
	player_received = int(d.get("player_received", 0))
	_build_ring()
	return true
