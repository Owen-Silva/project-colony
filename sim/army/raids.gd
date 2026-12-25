extends RefCounted
## Raids core (stage 5 army, wave 0 lane A5a): bandit camps, the daily raid decision, the co-op scaling
## function, raid target selection, difficulty (Peaceful = no raids) and the offline / new-colony full
## shields (mod 0). Pure sim state: integers only, ids ascending, no Dictionary iteration in rules, no RNG
## (every pick is our own integer hash of the world seed, an id and a tick). Model: research/army-model.md s7,
## research/army-plan.md s4. This file is self-contained: nothing in the sim calls it until wave 1 wires it.
##
## Cost: `tick(t)` is one int compare on every tick that is not an event tick. Event ticks (each camp's daily
## turn at its own hashed phase, a raid arriving, the world day boundary) walk the camps and raids once:
## O(camps + raids), no allocation unless a raid launches or arrives.
##
## ---------------------------------------------------------------------------------------------------------
## HOOKS FOR WAVE 1 (army-wire-sim / army-raids-wire / army-pvp). Nothing below is wired yet; the fenced files
## (sim/sim.gd, sim/commands.gd, sim/colony.gd, sim/creatures.gd, existing sim/army/*.gd) need these edits:
##  H1 sim.gd _reset_survival(): `raids = Raids.new(); raids.setup(seed, difficulty)`; and
##     `raids.site_ok = func(tx, ty) -> bool` (land tile, not water/ice/mountain, no building within
##     REGROW_CLEAR_TILES). Optional: without it every proposed site is accepted.
##  H2 sim.gd step(): `raids.tick(tick)` after creatures.step, before army.tick. Then, only when
##     `raids.arrived_count() > 0`: for each rid in `raids.take_arrived()`: read `raids.raid_info(rid)` and
##     materialize the party with `army.spawn(kind, AD.Faction.BANDIT, px, py, sq)` per `info.kinds` at
##     `info.edge` (the APPROACH point 60 tiles out on the camp->colony line), give the squad an attack order
##     on the target colony, call the TARGET's `players[info.pid].families.note_raid(tick)` (not the acting
##     player's compat `families`) and log `info.cause` to News. A raid whose target is shielded on arrival is
##     called off inside tick() (survivors home, no loot) and never appears in take_arrived().
##  H3 sim.gd step(): colony inputs, deterministic and on the same tick on every peer: every
##     INPUT_REFRESH_TICKS (tick % INPUT_REFRESH_TICKS == 0, before raids.tick) and when a colony is founded,
##     `raids.set_colony(pid, cx, cy, wealth, defence, founded_tick, has_walls)`.
##     wealth = buildings 50 % + stock 100 % (treasury 0), in the units of WEALTH_UNIT;
##     defence = power of soldiers + manned towers + turrets with ammo, a bandit thug = UNIT_POWER.
##  H4 presence (mp-net-int owns the connect/disconnect command): `raids.set_presence(pid, online, tick)`
##     applied in Sim._apply on the command's tick. Removing a colony: `raids.remove_colony(pid)`.
##  H5 commands.gd / sim.gd: WORLD-scope, host-only difficulty change -> `raids.set_difficulty(d, tick)`.
##  H6 army combat (army-raids-wire): when a raid party is wiped out or retreats home,
##     `raids.resolve_raid(rid, survivors, loot_taken, tick)` (loot_taken already capped by
##     `info.loot_cap_pct`; Hard parties are killers, Chill parties are thieves).
##  H7 army combat vs a camp (player squads attack a camp tile): `var loot = raids.damage_camp(cid, killed,
##     attacker_pid, tick)`; loot > 0 means the camp fell: credit it to the last-hit player's colony stock.
##     `raids.camp_garrison(cid)` gives the defenders to materialize while a squad is within 40 tiles.
##  H8 save: `Sim.to_dict()["raids"] = raids.to_dict()` only when `not raids.is_empty()`; load:
##     `raids.from_dict(d.get("raids", {}))` (absent = fresh). No version bump (lead bumps at integration).
##  H9 hash: `Sim.state_array()` appends `raids.canonical()` only when non-empty (peace hashes unchanged).
##  H10 join snapshot (mp-net-int): same dict as H8.
##  H11 relations.gd (army-pvp): a defeated Chill colony's 2-day re-protection also calls
##     `raids.reprotect(pid, tick)`; PvP protection itself lives in relations.gd, not here.
##  H12 creatures.gd (done, A5b): creatures.gd has `var raids = null` (not saved). sim.gd sets
##     `creatures.raids = raids` wherever either is (re)created (_reset_survival, load). Its multiplayer spawn
##     sizes each present player's night pack with `Raids.creature_pack(per, raids.colony_mod_bp(pid, tick))`:
##     unchanged at full strength, 0 while that colony is shielded. raids null (or the N=1 path) = no change.
##  H13 view (read only): `camp_count()`, `camp_xy(cid)`, `camp_alive(cid)`, `camp_strength(cid)`,
##     `raid_count()`, `raid_info(...)` for map dots and ETA.
##  H14 v0.2.1 L9 raids by era (army-modern 6.3; wired by L11, nothing here calls the sim):
##     `raids.colony_era = func(pid): return <that colony's tech.era(), 0 when none>` wherever raids is (re)created
##     (not saved; unset = every raid era 0 = v0.2.0). The sim spawns `Raids.KINDS_ALL` (not its 4-kind list) from
##     `raid_info(rid).kinds`. Loot: after the goods `_raid_rob`, `Raids.loot_arms(colony.arms, colony.arms_market,
##     cap_pct, carry_left)` takes arms goods under the same caps. `raid_info.unsupplied` = never fit, refuel or
##     reload these squads, and never charge them ammo per shot (bandits are not supplied).
## ---------------------------------------------------------------------------------------------------------

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const ArmsScr = preload("res://sim/army/arms.gd")              # L9 arms loot (ids, grades)
const ArmsMarketScr = preload("res://sim/army/arms_market.gd")  # L9 arms loot (maker rows)

# --- Tunables (army-tune owns the numbers; every open question for Owen is a named const) ------------------

const DAY := Defs.DAY_TICKS
const PLAYERS := AD.PLAYERS_MAX            # colony slots, pid 0..5
const INPUT_REFRESH_TICKS := DAY / 10      # H3: how often the sim pushes colony wealth/defence (one game minute)

# Co-op scaling (plan s4): strength x (1 + k x (n_present - 1) / 2), k in basis points.
const COOP_K_BP := 3000
# Base party size by difficulty [PEACEFUL, CHILL, HARD]: BASE_UNITS + day / BASE_DAYS_PER_UNIT, capped.
const BASE_UNITS := [0, 3, 4]
const BASE_DAYS_PER_UNIT := [1, 3, 2]
const BASE_CAP := [0, 30, 60]
# Wealth lure (army-model 7.2): lure_bp = min(LURE_CAP_BP, undefended / WEALTH_UNIT); strength x (1 + lure).
const WEALTH_UNIT := 25
const LURE_CAP_BP := 4000
const DEF_COVER := 100                     # wealth one point of defence power keeps "defended"
const UNIT_POWER := 10                     # one bandit thug in defence-power points
# Daily decision (army-model 7.2): attack when need + lure + patience + grudge - risk >= THRESH.
const THRESH_BP := [0, 3500, 2000]         # Peaceful never raids
const FIRST_RAID_DAY := [0, 3, 2]          # no raid before this game day
const NEED_HUNGRY_BP_PER_DAY := 1000
const NEED_HUNGRY_CAP_BP := 3000
const NEED_GROW_BP := 500                  # camp below its cap wants more
const PATIENCE_BP_PER_DAY := 600           # days since this camp last raided keep raids coming
const PATIENCE_CAP_BP := 3000
const GRUDGE_BP := 1500
const GRUDGE_DAYS := 10
const RISK_BP := 6000                      # risk = defence * RISK_BP / camp power
# Shields (Owen's answered table, plan s7 DECIDED; binding for wave 1): both are FULL shields, mod 0.
# "colonies can't be raided while their owner is offline": after OFFLINE_GRACE_TICKS of being offline (a crash or
# lag is not an exploit) until RETURN_WINDOW_TICKS after reconnecting. At 30 tps and /speed 1 that is 5 and 2 real
# minutes; at /speed 2 or 3 the sim runs 2-3x the ticks per real second, so the windows are 1/2 or 1/3 as long.
# "new colonies can't be attacked for their first 2 in-game days": PROTECTION_TICKS from the founding tick; a
# defeated Chill colony's reprotect() gives the same full shield. A colony at mod 0 is never picked as a target,
# a raid marching at it is called off when it arrives, and creature packs use creature_pack() (0 at mod 0).
const OFFLINE_RAID_BP := 0
const OFFLINE_GRACE_TICKS := 5 * 60 * 30   # 9000 ticks: 5 real minutes at 30 tps (Defs.DAY_TICKS = 30 * 600)
const RETURN_WINDOW_TICKS := 2 * 60 * 30   # 3600 ticks: 2 real minutes
const PROTECTION_DAYS := 2
const PROTECTION_TICKS := PROTECTION_DAYS * DAY
const PROTECTED_RAID_BP := 0
# Targeting (plan s4): most undefended wealth, round robin on ties, per-colony cooldown, never twice in a row.
const TARGET_COOLDOWN_TICKS := DAY
# Camps (army-model 7.1).
const CAMP_START_STRENGTH := 3
const CAMP_CAP_BASE := 6
const CAMP_CAP_PER_TIER := 6               # cap = (base + tier * per) x coop
const GROW_DAYS := 3
const TIER_DAYS := [20, 60, 120]           # world day at which tier 1, 2, 3 begin
const CAMP_START_STOCK := 30
const CAMP_FORAGE_PER_DAY := 4             # + per tier, same amount
const SHRINK_DAYS := 3                     # hungry this many days in a row: lose a man
const CAMP_COOLDOWN_BASE_DAYS := 2         # after a raid: base + strength / 2 days
const CAMPS_PER_COLONY_START := 1
const CAMP_SPAWN_DAYS := 10                # one more camp per colony every N days
const CAMPS_PER_COLONY_MAX := 4
const CAMP_DIST_MIN := 80                  # tiles (Chebyshev) from every colony
const CAMP_DIST_MAX := 140
const SITE_TRIES := 8
const REACH_BASE := 150                    # tiles; + REACH_PER_UNIT x strength
const REACH_PER_UNIT := 15
const MARCH_TICKS_PER_TILE := 30           # one tile per second
const APPROACH_TILES := 60                 # materialize point (army-model 7.3)
const RANGED_BP := 2000
const SAPPER_BP := 1000                    # only once the camp has seen walls
const BOSS_TIER := 2
const LOOT_CAP_PCT := [0, 10, 100]         # Chill thieves take at most 10 % per raid; Hard has no cap
# v0.2.1 L9 (army-modern 6.3): raids by era. Raid era = min(colony era, world tier), fixed at launch, 0..ERA_MAX.
# The v0.2.0 split above (RANGED_BP / SAPPER_BP / boss) is computed first and unchanged; the era only renames
# slots: era >= 1 arms MUSKET_BP of the thugs with muskets and turns the sapper into a bomber; era 2 turns the
# archers into gunners, and the boss into a bandit_technical once the camp itself is TECH_CAMP_TIER.
const ERA_MAX := 2
const MUSKET_BP := 5000
const TECH_CAMP_TIER := 3
const TAG_ERA := 0x65726131                # "era1": keeps the era rows apart in canonical()
## Every bandit kind a raid can field, in spawn order (era 0 parties spawn exactly the v0.2.0 order: thug,
## archer, sapper, boss; the era kinds sit next to the slot they replace). raid_info "kinds" has all of them.
const KINDS_ALL := ["bandit_thug", "bandit_musket", "bandit_archer", "bandit_gunner", "bandit_sapper",
	"bandit_bomber", "bandit_boss", "bandit_technical"]
const LOOT_BASE := 20
const LOOT_PER_TIER := 20
const REGROW_DAYS := 30
const REGROW_CLEAR_TILES := 20             # a building this close keeps a fallen camp from regrowing (site_ok)

# Hash salts.
const SALT_PHASE := 0x52a1d
const SALT_SITE := 0x5173e
const SALT_SCHED := 0x5c4ed

const NEVER := 1 << 50                   # "no event": a power of two, exact after a JSON round trip
const E12 := 1000000000000

# Camp row fields (flat PackedInt64Array, stride C_N; camp id == row).
enum { C_X, C_Y, C_HOME, C_STR, C_TIER, C_STOCK, C_HUNGRY, C_GROW, C_ALIVE, C_NEXT, C_COOL, C_LAST_RAID,
	C_GRUDGE_PID, C_GRUDGE_UNTIL, C_REGROW_AT, C_WALLS_SEEN, C_AWAY, C_N }
# Raid row fields (flat, stride R_N; rows removed on resolve, ids ascending).
enum { R_ID, R_CAMP, R_PID, R_UNITS, R_MELEE, R_RANGED, R_SAPPER, R_BOSS, R_LAUNCH, R_ARRIVE, R_STATE,
	R_NEED, R_LURE, R_PATIENCE, R_GRUDGE, R_RISK, R_MOD_BP, R_LOOT, R_N }
# MARCH (a closed-form Force) -> ARRIVED (take_arrived) -> ASSAULT (unit rows, heading in; the sim's H2) ->
# LEAVING (loot taken, broke off or out of time: walking back to the edge) -> resolve_raid (wiped or home).
enum { RS_MARCH, RS_ARRIVED, RS_ASSAULT, RS_LEAVING }

# Party tunables (H2/H6, the sim's party pass; army-model 7.3-7.5).
const PARTY_CHECK_TICKS := 30              # the sim looks at its parties every second (only while one exists)
const LOOT_REACH_TILES := 6                # a party this close to the target's home takes its loot and turns back
const CARRY_PER_UNIT := 10                 # goods one raider carries home
const STAY_TICKS := DAY / 2                # time on site before a party gives up (its rations, army-model 7.5)
const LEAVE_TICKS := APPROACH_TILES * MARCH_TICKS_PER_TILE * 2   # the walk back out; then it is gone anyway
# Colony slot fields (flat, stride K_N, one slot per pid).
enum { K_ON, K_X, K_Y, K_WEALTH, K_DEF, K_PROT_FROM, K_WALLS, K_ONLINE, K_OFF_SINCE, K_BACK_UNTIL, K_LAST_RAID,
	K_RAIDS, K_N }

const VERSION := 1

var seed := 0
var difficulty: int = Defs.Difficulty.CHILL
var site_ok: Callable                      # H1; not saved (the sim sets it on attach)
var colony_era: Callable                   # L9: (pid) -> the colony's tech era 0..2; not saved; unset = era 0
var r_era := PackedInt64Array()            # L9: [rid, era, tech] rows for raids with era > 0, ids ascending

var camps := PackedInt64Array()
var raids := PackedInt64Array()
var cols := PackedInt64Array()
var next_raid_id := 0
var last_target := -1
var sched_hash := 0                        # rolling hash of every launch (tick, camp, pid, units)
var launched := 0
var called_off := 0                        # raids that reached a target that was shielded by then (went home)
var _next_world := 0                       # next world day boundary
var _next_event := 0
var _arrived := PackedInt32Array()         # raid ids arrived this tick; the sim takes them at once (H2)
var parties := PackedInt64Array()          # [rid, army squad] rows, ascending (H2/H6; saved and hashed when any)
var garr := PackedInt64Array()             # [camp, army squad, toucher pid] rows, ascending (H7 garrisons; saved and hashed when any)

# --- Dormant rule (wave 1 coordinator Decision 1; army-model 7.1 lazy sources) -----------------------------
# The Sim sets `lazy`. A lazy Raids is DORMANT until its first army event (a raid launches, a player squad
# touches a camp via damage_camp, a raid is called off): canonical() and to_dict() stay empty, and a load
# without a "raids" key rebuilds the camps with rebuild() as a pure function of the seed, the colonies'
# registrations (pid, home tile, founding tick), the difficulty and the presence state relations saved.
# A dormant state that stops being such a function (the difficulty changed after events ran, a present-count
# cap differed from the all-online cap at a growth step, a colony was removed or re-protected) is PINNED:
# saved (so a load is exact) but still not hashed. Standalone (lazy false) behaves as before.
var lazy := false
var awake := false
var pinned := false
var replay := false                        # inside rebuild(): launches are suppressed (a dormant world never launched)
var site_clear: Callable                   # regrow only: no building near; spawns use site_ok (terrain only); not saved
var _ran := false                          # an event was processed (derived; rebuild and from_dict set it)

func _init() -> void:
	cols.resize(PLAYERS * K_N)
	for p in PLAYERS:
		_k_clear(p)

func setup(world_seed: int, diff: int) -> void:
	seed = world_seed
	difficulty = diff
	_next_event = 0
	_next_world = 0

# --- Pure scaling (static: creature raids use the same curve, H12) ----------------------------------------

## Co-op multiplier in basis points for n present players (1..6): 10000 + k (n - 1) / 2.
static func coop_bp(n_present: int) -> int:
	return 10000 + COOP_K_BP * (clampi(n_present, 1, PLAYERS) - 1) / 2

## Base party size for a game day and difficulty (before wealth, co-op and the offline/protection rule).
static func base_units(day: int, diff: int) -> int:
	if diff <= Defs.Difficulty.PEACEFUL or diff > Defs.Difficulty.HARD:
		return 0
	return mini(int(BASE_CAP[diff]), int(BASE_UNITS[diff]) + maxi(0, day) / int(BASE_DAYS_PER_UNIT[diff]))

## Lure of undefended wealth, basis points 0..LURE_CAP_BP.
static func lure_bp(undefended: int) -> int:
	return mini(LURE_CAP_BP, maxi(0, undefended) / WEALTH_UNIT)

## Wealth not covered by defence.
static func undefended(wealth: int, defence: int) -> int:
	return maxi(0, wealth - maxi(0, defence) * DEF_COVER)

## THE scaling function: raid units = base(day) x (1 + lure) x coop(n) x mod, rounded half up, at least 1
## (0 on Peaceful or a full shield, mod_bp 0). Integer only: the product stays under 2^53.
static func raid_units(day: int, diff: int, undef: int, n_present: int, mod_bp: int) -> int:
	var b := base_units(day, diff)
	if b <= 0 or mod_bp <= 0:
		return 0
	var num: int = b * (10000 + lure_bp(undef)) * coop_bp(n_present) * mini(mod_bp, 10000)
	return maxi(1, (num + E12 / 2) / E12)

## The reduced-strength rule as one function: min of the offline and protection reductions.
static func strength_mod_bp(offline_reduced: bool, protected_: bool) -> int:
	var m := 10000
	if offline_reduced:
		m = mini(m, OFFLINE_RAID_BP)
	if protected_:
		m = mini(m, PROTECTED_RAID_BP)
	return m

static func tier_for_day(day: int) -> int:
	var t := 0
	for d in TIER_DAYS:
		if day >= int(d):
			t += 1
	return t

## Hand-rolled 31-bit integer hash (same mix as families.gd; never Godot's hash()).
static func _hash3(a: int, b: int, c: int) -> int:
	var h := ((a & 0x7fffffff) * 374761393 + (b & 0x7fffffff) * 668265263 + (c & 0xffffffff) * 1103515245) & 0xffffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0xffffffff
	h = ((h ^ (h >> 12)) * 0x297a2d39) & 0xffffffff
	return (h ^ (h >> 15)) & 0x7fffffff

# --- Inputs (H3, H4, H5, H11) ------------------------------------------------------------------------------

func set_colony(pid: int, cx: int, cy: int, wealth: int, defence: int, founded_tick: int, has_walls: bool) -> void:
	if pid < 0 or pid >= PLAYERS:
		return
	var o := pid * K_N
	if cols[o + K_ON] == 0:
		_k_clear(pid)
		cols[o + K_ON] = 1
		cols[o + K_ONLINE] = 1
		cols[o + K_PROT_FROM] = founded_tick
	cols[o + K_X] = posmod(cx, Defs.WORLD_W)
	cols[o + K_Y] = cy
	cols[o + K_WEALTH] = maxi(0, wealth)
	cols[o + K_DEF] = maxi(0, defence)
	cols[o + K_WALLS] = 1 if has_walls else 0

func remove_colony(pid: int) -> void:
	if pid >= 0 and pid < PLAYERS:
		if lazy and not awake and cols[pid * K_N + K_ON] == 1:
			pinned = true
		_k_clear(pid)

## A defeated colony's re-protection (plan: Chill rebuild gets the same 2-day window).
func reprotect(pid: int, t: int) -> void:
	if pid >= 0 and pid < PLAYERS and cols[pid * K_N + K_ON] == 1:
		if lazy and not awake:
			pinned = true
		cols[pid * K_N + K_PROT_FROM] = t

## Presence (a tick-stamped command): offline colonies are raided at reduced strength after the grace, and
## stay reduced for the return window after reconnecting.
func set_presence(pid: int, online: bool, t: int) -> void:
	if pid < 0 or pid >= PLAYERS or cols[pid * K_N + K_ON] == 0:
		return
	var o := pid * K_N
	if online:
		if cols[o + K_ONLINE] == 0 and t >= cols[o + K_OFF_SINCE] + OFFLINE_GRACE_TICKS:
			cols[o + K_BACK_UNTIL] = t + RETURN_WINDOW_TICKS
		elif cols[o + K_ONLINE] == 0 and cols[o + K_BACK_UNTIL] >= cols[o + K_OFF_SINCE] + OFFLINE_GRACE_TICKS:
			cols[o + K_BACK_UNTIL] -= OFFLINE_GRACE_TICKS   # past_grace
		if lazy and cols[o + K_ONLINE] == 0:
			cols[o + K_OFF_SINCE] = -1   # dead once online: canonical, so a rebuilt slot hashes the same
		cols[o + K_ONLINE] = 1
	elif cols[o + K_ONLINE] == 1:
		cols[o + K_ONLINE] = 0
		cols[o + K_OFF_SINCE] = t

## The world stood still while pid was away: his shield is up now, however few ticks ran since he left. The same mark as
## in relations.gd (words there); Sim._rest_away calls both.
func past_grace(pid: int, t: int) -> void:
	if pid >= 0 and pid < PLAYERS and cols[pid * K_N + K_ON] == 1 and cols[pid * K_N + K_ONLINE] == 0 \
			and not colony_offline_reduced(pid, t):
		var o := pid * K_N
		cols[o + K_BACK_UNTIL] = maxi(cols[o + K_BACK_UNTIL], cols[o + K_OFF_SINCE]) + OFFLINE_GRACE_TICKS

func set_difficulty(diff: int, t: int) -> void:
	if lazy and not awake and _ran and diff != difficulty:
		pinned = true   # events already ran at the old difficulty: a rebuild at the new one would differ
	difficulty = diff
	if diff != Defs.Difficulty.PEACEFUL:
		_next_event = mini(_next_event, t)
		_next_world = mini(_next_world, (t / DAY + 1) * DAY)

func _k_clear(pid: int) -> void:
	var o := pid * K_N
	for f in K_N:
		cols[o + f] = 0
	cols[o + K_OFF_SINCE] = -1
	cols[o + K_BACK_UNTIL] = -1
	cols[o + K_LAST_RAID] = -NEVER

## Colonies registered and online (at least 1 when any colony exists).
func present_players() -> int:
	var n := 0
	for p in PLAYERS:
		if cols[p * K_N + K_ON] == 1 and cols[p * K_N + K_ONLINE] == 1:
			n += 1
	return maxi(1, n)

func colony_count() -> int:
	var n := 0
	for p in PLAYERS:
		n += int(cols[p * K_N + K_ON])
	return n

func colony_offline_reduced(pid: int, t: int) -> bool:
	var o := pid * K_N
	if cols[o + K_ONLINE] == 0:
		return maxi(t, cols[o + K_BACK_UNTIL]) >= cols[o + K_OFF_SINCE] + OFFLINE_GRACE_TICKS
	return t < cols[o + K_BACK_UNTIL]

func colony_protected(pid: int, t: int) -> bool:
	var f: int = cols[pid * K_N + K_PROT_FROM]
	return t >= f and t < f + PROTECTION_TICKS

## Raid strength on colony pid at tick t in basis points: 10000 full, 0 = shielded. A pid raids does not know
## (out of range or never registered) has no shield: 10000.
func colony_mod_bp(pid: int, t: int) -> int:
	if pid < 0 or pid >= PLAYERS or cols[pid * K_N + K_ON] == 0:
		return 10000
	return strength_mod_bp(colony_offline_reduced(pid, t), colony_protected(pid, t))

## Shielded (offline after the grace, in the return window, or protected): no raid and no creature pack.
func colony_shielded(pid: int, t: int) -> bool:
	return colony_mod_bp(pid, t) <= 0

## H12, THE creature pack rule (shared with raid_units' mod handling): `per` creatures at full strength, 0 at a
## full shield, scaled half up (at least 1) in between. Integer only; per is unchanged at mod 10000, so creature
## hashes stay equal whenever no shield applies.
static func creature_pack(per: int, mod_bp: int) -> int:
	if per <= 0 or mod_bp <= 0:
		return 0
	if mod_bp >= 10000:
		return per
	return maxi(1, (per * mod_bp + 5000) / 10000)

# --- Ticking ----------------------------------------------------------------------------------------------

## Call once per sim tick (H2). One compare unless something is due on this tick.
func tick(t: int) -> void:
	if t >= _next_event:
		_process(t)

## Processes every event up to and including t_end in order: the same state as calling tick() on every tick.
func run_until(t_end: int) -> void:
	var guard := 0
	while _next_event <= t_end and guard < 1000000:
		_process(_next_event)
		guard += 1

func _process(t: int) -> void:
	_ran = true
	if lazy:
		for p in PLAYERS:   # a return window that ended is dead state: canonical (-1), as a rebuild has it
			if cols[p * K_N + K_ON] == 1 and cols[p * K_N + K_BACK_UNTIL] != -1 and cols[p * K_N + K_BACK_UNTIL] <= t:
				cols[p * K_N + K_BACK_UNTIL] = -1
	if difficulty <= Defs.Difficulty.PEACEFUL:
		_next_event = NEVER
		return
	if t >= _next_world:
		_world_day(t)
		_next_world = (t / DAY + 1) * DAY
	var nc := camps.size() / C_N
	for c in nc:
		if camps[c * C_N + C_NEXT] <= t:
			_camp_turn(c, t)
	var nr := raids.size() / R_N
	var off := PackedInt32Array()
	for r in nr:
		var o := r * R_N
		if raids[o + R_STATE] == RS_MARCH and raids[o + R_ARRIVE] <= t:
			var pid: int = raids[o + R_PID]
			if cols[pid * K_N + K_ON] == 0 or colony_mod_bp(pid, t) <= 0:
				off.append(int(raids[o + R_ID]))   # the target went offline / got re-protected / left: called off
				continue
			raids[o + R_STATE] = RS_ARRIVED
			_arrived.append(int(raids[o + R_ID]))
	for rid in off:   # ids ascending; every man walks home, no loot
		var q := _raid_row(rid) * R_N
		resolve_raid(rid, int(raids[q + R_UNITS]), 0, t)
		called_off += 1
	_recompute_next()

func _recompute_next() -> void:
	var n := _next_world
	var nc := camps.size() / C_N
	for c in nc:
		n = mini(n, camps[c * C_N + C_NEXT])
	var nr := raids.size() / R_N
	for r in nr:
		if raids[r * R_N + R_STATE] == RS_MARCH:
			n = mini(n, raids[r * R_N + R_ARRIVE])
	_next_event = n

## World day boundary: tops up camps so every colony has its share (spawn).
func _world_day(t: int) -> void:
	var nk := colony_count()
	if nk == 0:
		return
	var day := t / DAY
	var per := mini(CAMPS_PER_COLONY_MAX, CAMPS_PER_COLONY_START + day / CAMP_SPAWN_DAYS)
	var guard := 0
	while camps.size() / C_N < nk * per and guard < PLAYERS * CAMPS_PER_COLONY_MAX:
		guard += 1
		var home := _home_wanting_camp(per)
		if home < 0 or not _spawn_camp(home, t):
			break

## The registered colony with the fewest camps homed to it (below `per`), ties to the lower pid.
func _home_wanting_camp(per: int) -> int:
	var best := -1
	var best_n := per
	for p in PLAYERS:
		if cols[p * K_N + K_ON] == 0:
			continue
		var n := 0
		for c in camps.size() / C_N:
			if camps[c * C_N + C_HOME] == p:
				n += 1
		if n < best_n:
			best_n = n
			best = p
	return best

## Proposes sites on a square ring CAMP_DIST_MIN..MAX tiles around the home colony, by hash; first one
## clear of every colony (and accepted by site_ok) wins. False when none fits (retried next day).
func _spawn_camp(home: int, t: int) -> bool:
	var cid := camps.size() / C_N
	var hx: int = cols[home * K_N + K_X]
	var hy: int = cols[home * K_N + K_Y]
	for k in SITE_TRIES:
		var h := _hash3((seed & 0x7fffffff) ^ SALT_SITE, cid, k)
		var d: int = CAMP_DIST_MIN + h % (CAMP_DIST_MAX - CAMP_DIST_MIN + 1)
		var off: int = (h >> 8) % (2 * CAMP_DIST_MAX + 1) - CAMP_DIST_MAX
		var side: int = (h >> 20) & 3
		var dx := d if side == 0 else (-d if side == 1 else off)
		var dy := d if side == 2 else (-d if side == 3 else off)
		var tx := posmod(hx + dx, Defs.WORLD_W)
		var ty := clampi(hy + dy, 8, Defs.WORLD_H - 9)
		if _too_close(tx, ty):
			continue
		if site_ok.is_valid() and not bool(site_ok.call(tx, ty)):
			continue
		_add_camp(tx, ty, home, t)
		return true
	return false

func _too_close(tx: int, ty: int) -> bool:
	for p in PLAYERS:
		if cols[p * K_N + K_ON] == 1 and _cheb(tx, ty, cols[p * K_N + K_X], cols[p * K_N + K_Y]) < CAMP_DIST_MIN:
			return true
	return false

static func _cheb(ax: int, ay: int, bx: int, by: int) -> int:
	var dx := absi(posmod(ax - bx + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2)
	return maxi(dx, absi(ay - by))

## Adds a camp row (also the public spawn for world gen / tests). Returns its id. A camp placed from outside the
## schedule cannot be rebuilt on load, so it wakes a lazy raids (Decision 1: hashed and saved from here on).
func add_camp(tx: int, ty: int, home: int, t: int) -> int:
	awake = true
	return _add_camp(posmod(tx, Defs.WORLD_W), ty, home, t)

func _add_camp(tx: int, ty: int, home: int, t: int) -> int:
	var cid := camps.size() / C_N
	camps.resize(camps.size() + C_N)
	var o := cid * C_N
	camps[o + C_X] = tx
	camps[o + C_Y] = ty
	camps[o + C_HOME] = home
	camps[o + C_STR] = CAMP_START_STRENGTH
	camps[o + C_TIER] = tier_for_day(t / DAY)
	camps[o + C_STOCK] = CAMP_START_STOCK
	camps[o + C_HUNGRY] = 0
	camps[o + C_GROW] = 0
	camps[o + C_ALIVE] = 1
	# Each camp takes its daily turn at its own hashed phase of the day, first one a day from now.
	camps[o + C_NEXT] = t + 1 + _hash3((seed & 0x7fffffff) ^ SALT_PHASE, cid, 0) % DAY
	camps[o + C_COOL] = 0
	camps[o + C_LAST_RAID] = t
	camps[o + C_GRUDGE_PID] = -1
	camps[o + C_GRUDGE_UNTIL] = 0
	camps[o + C_REGROW_AT] = 0
	camps[o + C_WALLS_SEEN] = 0
	camps[o + C_AWAY] = 0
	_next_event = mini(_next_event, camps[o + C_NEXT])
	return cid

## The cap a rebuild computes: every registered colony counted present.
func _cap_all(c: int) -> int:
	return (CAMP_CAP_BASE + int(camps[c * C_N + C_TIER]) * CAMP_CAP_PER_TIER) * coop_bp(maxi(1, colony_count())) / 10000

func camp_cap(c: int) -> int:
	return (CAMP_CAP_BASE + int(camps[c * C_N + C_TIER]) * CAMP_CAP_PER_TIER) * coop_bp(present_players()) / 10000

## A camp's daily turn: eat, grow or shrink, tier up, then the raid decision. A fallen camp regrows here.
func _camp_turn(c: int, t: int) -> void:
	var o := c * C_N
	if camps[o + C_ALIVE] == 0:
		var ok_fn := site_clear if site_clear.is_valid() else site_ok
		if ok_fn.is_valid() and not bool(ok_fn.call(int(camps[o + C_X]), int(camps[o + C_Y]))):
			camps[o + C_NEXT] = t + DAY   # land taken: retry daily
			return
		camps[o + C_ALIVE] = 1
		camps[o + C_STR] = CAMP_START_STRENGTH
		camps[o + C_STOCK] = CAMP_START_STOCK
		camps[o + C_HUNGRY] = 0
		camps[o + C_GROW] = 0
		camps[o + C_LAST_RAID] = t
		camps[o + C_NEXT] = t + DAY
		return
	camps[o + C_NEXT] = t + DAY
	var day := t / DAY
	camps[o + C_TIER] = maxi(int(camps[o + C_TIER]), tier_for_day(day))
	var tier: int = camps[o + C_TIER]
	var stock: int = camps[o + C_STOCK] + CAMP_FORAGE_PER_DAY * (1 + tier)
	var eat: int = (camps[o + C_STR] + 1) / 2
	if stock >= eat:
		camps[o + C_STOCK] = stock - eat
		camps[o + C_HUNGRY] = 0
	else:
		camps[o + C_STOCK] = 0
		camps[o + C_HUNGRY] += 1
		if camps[o + C_HUNGRY] % SHRINK_DAYS == 0 and camps[o + C_STR] > 1:
			camps[o + C_STR] -= 1
	var cap := camp_cap(c)
	camps[o + C_GROW] += 1
	if camps[o + C_HUNGRY] == 0 and camps[o + C_GROW] >= GROW_DAYS:
		camps[o + C_GROW] = 0
		if lazy and not awake and not pinned and not replay \
				and (camps[o + C_STR] < cap) != (camps[o + C_STR] < _cap_all(c)):
			pinned = true   # an offline player changed this camp's cap: a rebuild (all online) could not know
		if camps[o + C_STR] < cap:
			camps[o + C_STR] += 1
	if replay:
		return   # rebuild(): a dormant world never launched, and a turn without a launch changes nothing else
	if day < int(FIRST_RAID_DAY[difficulty]) or t < camps[o + C_COOL] or camps[o + C_STR] <= 0:
		return
	var pid := pick_target(c, t)
	if pid < 0:
		return
	var k := pid * K_N
	var undef := undefended(int(cols[k + K_WEALTH]), int(cols[k + K_DEF]))
	var need := mini(NEED_HUNGRY_CAP_BP, int(camps[o + C_HUNGRY]) * NEED_HUNGRY_BP_PER_DAY) \
		+ (NEED_GROW_BP if camps[o + C_STR] < cap else 0)
	var lure := lure_bp(undef)
	var patience := mini(PATIENCE_CAP_BP, int((t - camps[o + C_LAST_RAID]) / DAY) * PATIENCE_BP_PER_DAY)
	var grudge := GRUDGE_BP if camps[o + C_GRUDGE_PID] == pid and t < camps[o + C_GRUDGE_UNTIL] else 0
	var risk: int = cols[k + K_DEF] * RISK_BP / maxi(1, camps[o + C_STR] * UNIT_POWER)
	if need + lure + patience + grudge - risk < int(THRESH_BP[difficulty]):
		return
	var mod := colony_mod_bp(pid, t)
	var units := mini(int(camps[o + C_STR]), raid_units(day, difficulty, undef, present_players(), mod))
	if units <= 0:
		return
	_launch(c, pid, units, t, need, lure, patience, grudge, risk, mod)

## Target: a registered colony within reach, not raided in the last TARGET_COOLDOWN_TICKS, not shielded
## (mod 0); the one with the most undefended wealth; ties go round robin after the last target by ascending
## pid; never the last target twice in a row while another candidate exists. -1 when none.
func pick_target(c: int, t: int) -> int:
	var o := c * C_N
	var reach: int = REACH_BASE + REACH_PER_UNIT * camps[o + C_STR]
	var best := -1
	var best_u := -1
	var alt := -1
	var alt_u := -1
	for i in PLAYERS:
		var p := (last_target + 1 + i) % PLAYERS if last_target >= 0 else i   # round-robin order
		var k := p * K_N
		if cols[k + K_ON] == 0 or t < cols[k + K_LAST_RAID] + TARGET_COOLDOWN_TICKS:
			continue
		if _cheb(int(camps[o + C_X]), int(camps[o + C_Y]), int(cols[k + K_X]), int(cols[k + K_Y])) > reach:
			continue
		if colony_mod_bp(p, t) <= 0:
			continue
		var u := undefended(int(cols[k + K_WEALTH]), int(cols[k + K_DEF]))
		if u > best_u:
			best_u = u
			best = p
		if p != last_target and u > alt_u:
			alt_u = u
			alt = p
	if best == last_target and alt >= 0:
		return alt
	return best

func _launch(c: int, pid: int, units: int, t: int, need: int, lure: int, patience: int, grudge: int,
		risk: int, mod: int) -> void:
	awake = true   # the first army event (Decision 1): hashed and saved from here on
	var o := c * C_N
	var k := pid * K_N
	if cols[k + K_WALLS] == 1:
		camps[o + C_WALLS_SEEN] = 1
	var boss := 1 if camps[o + C_TIER] >= BOSS_TIER and units >= 3 else 0
	var ranged := units * RANGED_BP / 10000
	var sapper := units * SAPPER_BP / 10000 if camps[o + C_WALLS_SEEN] == 1 else 0
	var melee := units - ranged - sapper - boss
	var dist := _cheb(int(camps[o + C_X]), int(camps[o + C_Y]), int(cols[k + K_X]), int(cols[k + K_Y]))
	var r := raids.size() / R_N
	raids.resize(raids.size() + R_N)
	var q := r * R_N
	raids[q + R_ID] = next_raid_id
	raids[q + R_CAMP] = c
	raids[q + R_PID] = pid
	raids[q + R_UNITS] = units
	raids[q + R_MELEE] = melee
	raids[q + R_RANGED] = ranged
	raids[q + R_SAPPER] = sapper
	raids[q + R_BOSS] = boss
	raids[q + R_LAUNCH] = t
	raids[q + R_ARRIVE] = t + maxi(1, dist - APPROACH_TILES) * MARCH_TICKS_PER_TILE
	raids[q + R_STATE] = RS_MARCH
	raids[q + R_NEED] = need
	raids[q + R_LURE] = lure
	raids[q + R_PATIENCE] = patience
	raids[q + R_GRUDGE] = grudge
	raids[q + R_RISK] = risk
	raids[q + R_MOD_BP] = mod
	var era := raid_era_for(pid, t)
	if era > 0:   # L9: sparse, so era-0 raids save and hash exactly as in v0.2.0
		var tech := 1 if era >= 2 and boss == 1 and camps[o + C_TIER] >= TECH_CAMP_TIER else 0
		r_era.append_array(PackedInt64Array([next_raid_id, era, tech]))
	next_raid_id += 1
	camps[o + C_COOL] = t + (CAMP_COOLDOWN_BASE_DAYS + camps[o + C_STR] / 2) * DAY
	camps[o + C_STR] -= units
	camps[o + C_AWAY] += units
	camps[o + C_LAST_RAID] = t
	cols[k + K_LAST_RAID] = t
	cols[k + K_RAIDS] += 1
	last_target = pid
	launched += 1
	sched_hash = _hash3(sched_hash ^ SALT_SCHED, (t & 0xffffffff), c * 4096 + pid * 512 + units)

# --- Raids by era (v0.2.1 L9, army-modern 6.3) --------------------------------------------------------------

## The era a raid launched now against pid would have: min(colony era, world tier), 0..ERA_MAX. Bandits are
## never ahead of the colony (colony era caps it) nor of the world (tier caps it). No colony_era hook = 0.
func raid_era_for(pid: int, t: int) -> int:
	if not colony_era.is_valid():
		return 0
	var ce := int(colony_era.call(pid))
	return clampi(mini(ce, tier_for_day(t / DAY)), 0, ERA_MAX)

func _era_row(rid: int) -> int:
	for e in r_era.size() / 3:
		if r_era[e * 3] == rid:
			return e
	return -1

## col 1 = era, col 2 = technical flag; 0 when the raid has no era row (era 0 or unknown).
func _era_col(rid: int, col: int) -> int:
	var e := _era_row(rid)
	return int(r_era[e * 3 + col]) if e >= 0 else 0

func raid_era(rid: int) -> int:
	return _era_col(rid, 1)

## The party by kind (every KINDS_ALL key, in that order) from the v0.2.0 slot counts and the raid's era.
## Era 0 = the v0.2.0 kinds. Era >= 1: MUSKET_BP of the thugs (rounded down) carry muskets and every sapper
## slot is a bomber. Era 2: every archer is a gunner; with `tech`, the boss slot is a bandit_technical.
static func era_kinds(melee: int, ranged: int, sapper: int, boss: int, era: int, tech: int) -> Dictionary:
	var musket := melee * MUSKET_BP / 10000 if era >= 1 else 0
	var bomber := sapper if era >= 1 else 0
	var gunner := ranged if era >= 2 else 0
	var techn := boss if era >= 2 and tech == 1 else 0
	return {"bandit_thug": melee - musket, "bandit_musket": musket, "bandit_archer": ranged - gunner,
		"bandit_gunner": gunner, "bandit_sapper": sapper - bomber, "bandit_bomber": bomber,
		"bandit_boss": boss - techn, "bandit_technical": techn}

## Arms loot (6.3): up to cap_pct % of the armoury (`arms`, colony.arms) and what the party can still carry
## (`carry` units, one arms unit = one good), every cell in proportion (item, then grade order), then any rounding
## remainder from the lowest cell up; then private shops (`market`, colony.arms_market) in ascending building id:
## the raid reaches bids.size() * cap_pct / 100 of them (so Chill, 10 %, only hits a colony with 10+ shops; Hard
## all), each one's held stock and made-but-unshipped deal units taken whole by ArmsMarket.loot(bid); what does not
## fit in the party's carry is scattered (lost). Returns the units carried off. cap_pct 0 (Peaceful) or carry 0 =
## nothing. Either side may be null. Fixed iteration order, integer math only.
static func loot_arms(arms, market, cap_pct: int, carry: int) -> int:
	if cap_pct <= 0 or carry <= 0:
		return 0
	var got := 0
	if arms != null:
		var cells: int = arms.stock.size()
		var total := 0
		for i in cells:
			total += int(arms.stock[i])
		var want := mini(total * cap_pct / 100, carry)
		if want > 0:
			var g_n: int = ArmsScr.GRADES
			for i in cells:
				var s := int(arms.stock[i])
				if s > 0:
					got += int(arms.take(i / g_n, i % g_n, s * want / total))
			for i in cells:
				if got >= want:
					break
				var s := int(arms.stock[i])
				if s > 0:
					got += int(arms.take(i / g_n, i % g_n, mini(s, want - got)))
	if market != null and got < carry:
		var bids: Array = []
		for m in int(market.makers_n()):
			bids.append(int(market.mk[m * ArmsMarketScr.MC + ArmsMarketScr.M_BID]))
		bids.sort()
		var reach := bids.size() * cap_pct / 100
		for j in reach:
			if got >= carry:
				break
			for row in market.loot(int(bids[j])):
				got += mini(int(row[2]), carry - got)
	return got

# --- Raid outputs (H2, H6) --------------------------------------------------------------------------------

func arrived_count() -> int:
	return _arrived.size()

## The raids that reached their APPROACH point this tick (ids ascending); clears the list.
func take_arrived() -> PackedInt32Array:
	var out := _arrived
	_arrived = PackedInt32Array()
	return out

func raid_count() -> int:
	return raids.size() / R_N

func _raid_row(rid: int) -> int:
	for r in raids.size() / R_N:
		if raids[r * R_N + R_ID] == rid:
			return r
	return -1

## Everything the sim needs to materialize a raid and write its news line. {} for an unknown id.
func raid_info(rid: int) -> Dictionary:
	var r := _raid_row(rid)
	if r < 0:
		return {}
	var q := r * R_N
	var c: int = raids[q + R_CAMP]
	var pid: int = raids[q + R_PID]
	var cx: int = camps[c * C_N + C_X]
	var cy: int = camps[c * C_N + C_Y]
	var kx: int = cols[pid * K_N + K_X]
	var ky: int = cols[pid * K_N + K_Y]
	var dx := posmod(cx - kx + Defs.WORLD_W / 2, Defs.WORLD_W) - Defs.WORLD_W / 2
	var dy := cy - ky
	var dist := maxi(1, maxi(absi(dx), absi(dy)))
	var ex := posmod(kx + dx * mini(dist, APPROACH_TILES) / dist, Defs.WORLD_W)
	var ey := ky + dy * mini(dist, APPROACH_TILES) / dist
	return {
		"id": rid, "camp": c, "pid": pid, "faction": AD.Faction.BANDIT, "units": int(raids[q + R_UNITS]),
		"kinds": era_kinds(int(raids[q + R_MELEE]), int(raids[q + R_RANGED]), int(raids[q + R_SAPPER]),
			int(raids[q + R_BOSS]), raid_era(rid), _era_col(rid, 2)),
		"era": raid_era(rid),
		"unsupplied": true,   # L9: bandits never burn fuel or ammo (6.3); the sim keeps them off the supply model
		"from": [cx, cy], "edge": [ex, ey], "target": [kx, ky],
		"launch": int(raids[q + R_LAUNCH]), "arrive": int(raids[q + R_ARRIVE]),
		"state": int(raids[q + R_STATE]), "mod_bp": int(raids[q + R_MOD_BP]),
		"cause": {"need": int(raids[q + R_NEED]), "lure": int(raids[q + R_LURE]),
			"patience": int(raids[q + R_PATIENCE]), "grudge": int(raids[q + R_GRUDGE]), "risk": int(raids[q + R_RISK])},
		"loot_cap_pct": int(LOOT_CAP_PCT[clampi(difficulty, 0, 2)]),
		"killers": difficulty == Defs.Difficulty.HARD,
	}

## The party is gone (wiped out or home): survivors rejoin a living camp, loot feeds it. False if unknown.
func resolve_raid(rid: int, survivors: int, loot_taken: int, _t: int) -> bool:
	var r := _raid_row(rid)
	if r < 0:
		return false
	var q := r * R_N
	var c: int = raids[q + R_CAMP]
	var o := c * C_N
	var sent: int = raids[q + R_UNITS]
	camps[o + C_AWAY] = maxi(0, camps[o + C_AWAY] - sent)
	if camps[o + C_ALIVE] == 1:
		camps[o + C_STR] += clampi(survivors, 0, sent)
		camps[o + C_STOCK] += maxi(0, loot_taken)
	# Remove the row, keeping ids ascending.
	var tail := raids.size() - R_N
	for i in range(q, tail):
		raids[i] = raids[i + R_N]
	raids.resize(tail)
	for i in _arrived.size():
		if _arrived[i] == rid:
			_arrived.remove_at(i)
			break
	var e := _era_row(rid)
	if e >= 0:
		var et := r_era.size() - 3
		for i in range(e * 3, et):
			r_era[i] = r_era[i + 3]
		r_era.resize(et)
	party_drop(rid)
	_recompute_next()
	return true

# --- Parties on the map (H2/H6: the sim's army squads for a materialized raid) ---------------------------------

func raid_state(rid: int) -> int:
	var r := _raid_row(rid)
	return int(raids[r * R_N + R_STATE]) if r >= 0 else -1

func set_raid_state(rid: int, st: int) -> void:
	var r := _raid_row(rid)
	if r >= 0:
		raids[r * R_N + R_STATE] = st

## Goods the party carries (taken from the target by the sim's party pass; fed to the camp on a return).
func raid_loot(rid: int) -> int:
	var r := _raid_row(rid)
	return int(raids[r * R_N + R_LOOT]) if r >= 0 else 0

func add_loot(rid: int, n: int) -> void:
	var r := _raid_row(rid)
	if r >= 0 and n > 0:
		raids[r * R_N + R_LOOT] += n

func party_add(rid: int, sq: int) -> void:
	var i := parties.size()
	parties.resize(i + 2)
	while i > 0 and (parties[i - 2] > rid or (parties[i - 2] == rid and parties[i - 1] > sq)):
		parties[i] = parties[i - 2]
		parties[i + 1] = parties[i - 1]
		i -= 2
	parties[i] = rid
	parties[i + 1] = sq

## The raid a squad fights for, -1 for none.
func party_raid(sq: int) -> int:
	for i in range(0, parties.size(), 2):
		if parties[i + 1] == sq:
			return int(parties[i])
	return -1

## The squads of a raid, ascending.
func party_squads(rid: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in range(0, parties.size(), 2):
		if parties[i] == rid:
			out.append(int(parties[i + 1]))
	return out

## Forget one squad (it died out); returns its raid id, -1 if it was none.
func party_drop_sq(sq: int) -> int:
	for i in range(0, parties.size(), 2):
		if parties[i + 1] == sq:
			var rid := int(parties[i])
			parties = parties.slice(0, i) + parties.slice(i + 2)
			return rid
	return -1

func party_drop(rid: int) -> void:
	var keep := PackedInt64Array()
	for i in range(0, parties.size(), 2):
		if parties[i] != rid:
			keep.append(parties[i])
			keep.append(parties[i + 1])
	parties = keep

## Raid ids with squads on the map, ascending.
func party_raids() -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in range(0, parties.size(), 2):
		if out.is_empty() or out[out.size() - 1] != parties[i]:
			out.append(int(parties[i]))
	return out

# --- Camps under attack (H7)--------------------------------------------------------------------------------

## H7 garrison rows: the Sim materializes a camp's men as BANDIT squads while a player squad is near. `pid` is the
## player whose squad touched the camp (credited for the fall when the killer is unknown). Materializing is an army
## event (Decision 1): the raids wake.
func garr_add(c: int, sq: int, pid: int) -> void:
	awake = true
	var i := garr.size()
	garr.resize(i + 3)
	while i > 0 and (garr[i - 3] > c or (garr[i - 3] == c and garr[i - 2] > sq)):
		garr[i] = garr[i - 3]
		garr[i + 1] = garr[i - 2]
		garr[i + 2] = garr[i - 1]
		i -= 3
	garr[i] = c
	garr[i + 1] = sq
	garr[i + 2] = pid

## The camp a squad garrisons, -1 for none.
func garr_cid(sq: int) -> int:
	for i in range(0, garr.size(), 3):
		if garr[i + 1] == sq:
			return int(garr[i])
	return -1

## The toucher pid of a garrison squad's row, -1 for none.
func garr_pid(sq: int) -> int:
	for i in range(0, garr.size(), 3):
		if garr[i + 1] == sq:
			return int(garr[i + 2])
	return -1

func garr_has(c: int) -> bool:
	for i in range(0, garr.size(), 3):
		if garr[i] == c:
			return true
	return false

## The garrison squads of a camp, ascending.
func garr_squads(c: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in range(0, garr.size(), 3):
		if garr[i] == c:
			out.append(int(garr[i + 1]))
	return out

## Forget one squad (it died out); returns its camp, -1 if it was none.
func garr_drop_sq(sq: int) -> int:
	for i in range(0, garr.size(), 3):
		if garr[i + 1] == sq:
			var c := int(garr[i])
			garr = garr.slice(0, i) + garr.slice(i + 3)
			return c
	return -1

func garr_drop(c: int) -> void:
	var keep := PackedInt64Array()
	for i in range(0, garr.size(), 3):
		if garr[i] != c:
			keep.append(garr[i])
			keep.append(garr[i + 1])
			keep.append(garr[i + 2])
	garr = keep

## Defenders a player squad meets at the camp: the men at home.
func camp_garrison(c: int) -> int:
	if c < 0 or c >= camps.size() / C_N or camps[c * C_N + C_ALIVE] == 0:
		return 0
	return int(camps[c * C_N + C_STR])

## Player squads killed `killed` defenders. Sets a grudge on the attacker; when none are left the camp falls,
## its loot goes to the last-hit player (returned; 0 if it still stands) and it regrows after REGROW_DAYS.
func damage_camp(c: int, killed: int, attacker_pid: int, t: int) -> int:
	if c < 0 or c >= camps.size() / C_N or camps[c * C_N + C_ALIVE] == 0 or killed <= 0:
		return 0
	awake = true   # a player squad touched the camp (Decision 1)
	var o := c * C_N
	camps[o + C_STR] = maxi(0, camps[o + C_STR] - killed)
	camps[o + C_GRUDGE_PID] = attacker_pid
	camps[o + C_GRUDGE_UNTIL] = t + GRUDGE_DAYS * DAY
	if camps[o + C_STR] > 0:
		return 0
	var loot: int = LOOT_BASE + camps[o + C_STOCK] + camps[o + C_TIER] * LOOT_PER_TIER
	camps[o + C_STOCK] = 0
	camps[o + C_ALIVE] = 0
	camps[o + C_HUNGRY] = 0
	camps[o + C_REGROW_AT] = t + REGROW_DAYS * DAY
	camps[o + C_NEXT] = camps[o + C_REGROW_AT]
	_recompute_next()
	return loot

func camp_count() -> int:
	return camps.size() / C_N

func camp_xy(c: int) -> Vector2i:
	return Vector2i(int(camps[c * C_N + C_X]), int(camps[c * C_N + C_Y]))

func camp_alive(c: int) -> bool:
	return camps[c * C_N + C_ALIVE] == 1

func camp_strength(c: int) -> int:
	return int(camps[c * C_N + C_STR])

func camp_field(c: int, f: int) -> int:
	return int(camps[c * C_N + f])

func colony_field(pid: int, f: int) -> int:
	return int(cols[pid * K_N + f])

# --- Save / hash (H8, H9, H10) -----------------------------------------------------------------------------

func _any_colony() -> bool:
	for p in PLAYERS:
		if cols[p * K_N + K_ON] == 1:
			return true
	return false

## Nothing to save: no camps, no raids, no colony registered.
func is_empty() -> bool:
	return camps.is_empty() and raids.is_empty() and not _any_colony()

## Hash words; empty until a camp or raid exists, so raid-free games hash as before.
func canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	if (lazy and not awake) or (camps.is_empty() and raids.is_empty()):
		return out
	out.append_array(PackedInt32Array([VERSION, difficulty, next_raid_id, last_target, sched_hash, launched,
		_next_world & 0x7fffffff, camps.size(), raids.size()]))
	if called_off != 0:
		out.append(called_off)
	for v in camps:
		out.append(v & 0xffffffff)
	for v in raids:
		out.append(v & 0xffffffff)
	for v in cols:
		out.append(v & 0xffffffff)
	if not parties.is_empty():   # squads on the map (H2): only while a party exists
		out.append(parties.size())
		for v in parties:
			out.append(v & 0xffffffff)
	if not garr.is_empty():   # camp garrisons on the map (H7): only while one exists
		out.append(0x67617272)   # tag: keeps these words apart from the party rows
		out.append(garr.size())
		for v in garr:
			out.append(v & 0xffffffff)
	if not r_era.is_empty():   # L9 raid eras: only while an era > 0 raid exists
		out.append(TAG_ERA)
		out.append(r_era.size())
		for v in r_era:
			out.append(v & 0xffffffff)
	return out

## What the live check compares (net/lockstep.gd "w:war"): canonical(), when the next event is due, and also a PINNED
## sleeping state, which is saved but not in canonical(). [] = nothing, or a sleeping state that any load works out again.
## Asleep, the colonies' wealth, defence and walls are left out: Sim._raids_event writes them before every event, and a
## machine that worked the camps out again has 0 there until then.
func live_words() -> Array:
	if awake or not lazy:
		var ca := canonical()
		return [ca, _next_event] if not ca.is_empty() else []
	if not pinned or is_empty():
		return []
	var k := cols.duplicate()
	for p in PLAYERS:
		k[p * K_N + K_WEALTH] = 0
		k[p * K_N + K_DEF] = 0
		k[p * K_N + K_WALLS] = 0
	return ["pinned", difficulty, next_raid_id, last_target, sched_hash, launched, called_off, _next_world, _next_event,
		camps, raids, k]

## Plain ints only (JSON-safe: every value stays at or under 2^50; the seed is a string, as in Sim.to_dict).
func to_dict() -> Dictionary:
	if is_empty() or (lazy and not awake and not pinned):
		return {}
	var d := {"v": VERSION, "diff": difficulty, "seed": str(seed), "next_raid": next_raid_id, "last": last_target,
		"hash": sched_hash, "launched": launched, "next_world": _next_world, "next_event": _next_event,
		"camps": Array(camps), "raids": Array(raids), "cols": Array(cols), "arrived": Array(_arrived)}
	if called_off != 0:
		d["off"] = called_off
	if awake:
		d["awake"] = true
	if pinned:
		d["pinned"] = true
	if not parties.is_empty():
		d["parties"] = Array(parties)
	if not garr.is_empty():
		d["garr"] = Array(garr)
	if not r_era.is_empty():
		d["r_era"] = Array(r_era)   # L9 (optional key: absent = every raid era 0, as in a v0.2.0 save)
	return d

## Accepts a to_dict() result after a JSON round trip (numbers as floats). {} = fresh (keeps seed/difficulty).
func from_dict(d: Dictionary) -> void:
	if d.is_empty():
		return
	awake = bool(d.get("awake", not lazy))
	pinned = bool(d.get("pinned", false))
	_ran = true
	difficulty = int(d.get("diff", difficulty))
	seed = int(d.get("seed", seed))
	next_raid_id = int(d.get("next_raid", 0))
	last_target = int(d.get("last", -1))
	sched_hash = int(d.get("hash", 0))
	launched = int(d.get("launched", 0))
	called_off = int(d.get("off", 0))
	_next_world = int(d.get("next_world", 0))
	_next_event = int(d.get("next_event", 0))
	camps = _ints(d.get("camps", []), C_N)
	raids = _ints(d.get("raids", []), R_N)
	parties = _ints(d.get("parties", []), 2)
	garr = _ints(d.get("garr", []), 3)
	r_era = _ints(d.get("r_era", []), 3)
	var kc := _ints(d.get("cols", []), K_N)
	if kc.size() == PLAYERS * K_N:
		cols = kc
	_arrived = PackedInt32Array()
	for v in d.get("arrived", []):
		_arrived.append(int(v))

## Dormant load (Decision 1): the state an unbroken dormant world has after its events up to t_last, from the
## colonies' registrations `regs` = [[pid, home_x, home_y, founded_tick], ...] (ascending founded, then pid),
## at the current difficulty, every colony online (the caller restores presence after). Launches suppressed.
func rebuild(regs: Array, t_last: int) -> void:
	camps = PackedInt64Array()
	raids = PackedInt64Array()
	r_era = PackedInt64Array()
	for p in PLAYERS:
		_k_clear(p)
	next_raid_id = 0
	last_target = -1
	sched_hash = 0
	launched = 0
	called_off = 0
	_next_world = 0
	_next_event = 0
	_arrived = PackedInt32Array()
	parties = PackedInt64Array()
	garr = PackedInt64Array()
	awake = false
	pinned = false
	_ran = false
	replay = true
	for r in regs:
		run_until(int(r[3]) - 1)
		set_colony(int(r[0]), int(r[1]), int(r[2]), 0, 0, int(r[3]), false)
	run_until(t_last)
	replay = false

## Presence after rebuild(), copied from relations' saved slot (its -NEVER "unset" maps to -1 here;
## past_grace in the first five minutes of a world leaves -OFFLINE_GRACE_TICKS or more).
func restore_presence(pid: int, online: bool, off_since: int, back_until: int, t: int) -> void:
	if pid < 0 or pid >= PLAYERS or cols[pid * K_N + K_ON] == 0:
		return
	var o := pid * K_N
	cols[o + K_ONLINE] = 1 if online else 0
	cols[o + K_OFF_SINCE] = -1 if online or off_since < -OFFLINE_GRACE_TICKS else off_since
	cols[o + K_BACK_UNTIL] = back_until if back_until > t else -1

static func _ints(a, stride: int) -> PackedInt64Array:
	var out := PackedInt64Array()
	if not (a is Array):
		return out
	var n: int = a.size() - a.size() % stride
	out.resize(n)
	for i in n:
		out[i] = int(a[i])
	return out
