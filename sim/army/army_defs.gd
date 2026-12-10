extends RefCounted
## Army tunables and the unit table (stage 5, lane A1). Pure data, all ints, no floats anywhere in sim/army.
## Binding surface: sim/army/ARMY_CONTRACT.md. Model: research/army-model.md sections 2-5 (numbers retuned
## against the real game: colonist speed 24 SUB/tick, colonist and hero 100 hp, stalker 40 hp / 8 dmg per 1.5 s).
## Units: hp in milli-hp (1000 = 1 hp), rates in basis points (10000 = 100 %), positions in SUB (256 per tile),
## ranges in tenths of a tile in the tables (converted to SUB at spawn), time in ticks (30 per second).

const Defs = preload("res://sim/defs.gd")

const SUB := Defs.SUB
const TPS := 30                       # ticks per second
const MILLI := 1000
const FRAC_BITS := 10                 # damage carries 1/1024 milli-hp remainders per target (never lost)

# --- Ids ----------------------------------------------------------------------------------------------
## Factions are small ints. 0 is the player colony (pid 0); civs count up from CIV_FIRST; players 1..5 take
## PLAYER_FAC_BASE.. (== Player.faction_of, net/MP_CONTRACT.md 1). Hostility: ArmyDefs.hostile().
enum Faction { PLAYER, BANDIT, BEAST, CIV_FIRST }
const FACTION_MAX := 24          # 3 fixed + up to 10 civs + room + 6 players (16..20 for pids 1..5)
const PLAYER_FAC_BASE := 16      # == Player.FACTION_BASE (no preload: Player is a sim file; a test checks they agree)
const PLAYERS_MAX := 6           # == Player.MAX

## Unit classes: the rows and columns of the counter matrix. Append only (saves store the class per unit).
enum Cls { SPEAR, BLADE, ARCHER, RIFLE, CAVALRY, MEDIC, BEAST, SWARM, FIXED }
const CLS_COUNT := 9
const CLS_NAMES := ["spear", "blade", "archer", "rifle", "cavalry", "medic", "beast", "swarm", "fixed"]

## Movement domains (room for ships, planes and starships: later stages add rows and a mover per domain).
enum Domain { LAND, SEA, AIR, SPACE }

## Unit states (Units.state). FREE rows are on the free list.
enum St { FREE, IDLE, MOVE, FIGHT, ROUT, DOWNED, GARRISON }
const STATE_NAMES := ["free", "idle", "move", "fight", "rout", "downed", "garrison"]

## Unit flag bits (UNITS "flags", Units.flags).
const F_RANGED := 1          # fires from range, uses ammo if "ammo" > 0
const F_NO_ROUT := 2         # hive creatures and constructs: morale is fixed, never routs
const F_BIG := 4             # 8 melee slots instead of 4
const F_FIXED := 8           # emplacement: never moves (turrets, towers)
const F_FINISHER := 16       # finishes downed enemies (beasts always; bandits only on Hard)
const F_BREACHER := 32       # prefers walls (sappers)
const F_LEADER := 64         # boss: leader aura
const F_CHARGE := 128        # cavalry: charge bonus after a run-up
const F_HEALER := 256        # medic
const F_WHEELS := 512        # wagons, guns, anything on wheels or tracks: never swims (bridges come in v0.2.2)

## Swimming: foot soldiers, riders and bandits swim; beasts, swarms, emplacements and wheels don't.
static func can_swim(cls: int, faction: int, flags: int) -> bool:
	if faction == Faction.BEAST or (flags & (F_FIXED | F_WHEELS)) != 0:
		return false
	return cls != Cls.BEAST and cls != Cls.SWARM and cls != Cls.FIXED

## Level of detail (Units.lod, Squads.lod). See ARMY_CONTRACT "LOD".
enum Lod { HOT, WARM, COLD }

# --- Unit table -------------------------------------------------------------------------------------
## hp (whole hp) and arm (armour) define every military thing. dmg per hit (whole hp), cd ticks between hits,
## rng tenths of a tile, pen armour penetration, hit base hit chance in bp (expected value, never rolled),
## spd percent of BASE_SPEED, supp suppression per shot, ammo rounds carried (0 = none needed), slots melee
## slots on it, sight tiles, threat for target picks, struct per-mille damage vs walls/structures.
const BASE_SPEED := Defs.COLONIST_SPEED     # 24 SUB/tick = 2.8 tiles/s
const UNITS := [
	{"id": "militia", "cls": Cls.SPEAR, "hp": 100, "arm": 20, "dmg": 11, "cd": 24, "rng": 20, "pen": 0, "hit": 7500,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0},
	{"id": "guard", "cls": Cls.BLADE, "hp": 110, "arm": 60, "dmg": 15, "cd": 20, "rng": 15, "pen": 10, "hit": 7500,
		"spd": 90, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0},
	{"id": "swordsman", "cls": Cls.BLADE, "hp": 100, "arm": 20, "dmg": 13, "cd": 22, "rng": 15, "pen": 5, "hit": 7500,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0},
	{"id": "archer", "cls": Cls.ARCHER, "hp": 90, "arm": 20, "dmg": 9, "cd": 36, "rng": 90, "pen": 10, "hit": 6500,
		"spd": 100, "supp": 2, "ammo": 30, "slots": 4, "sight": 13, "threat": 3, "struct": 300, "flags": F_RANGED},
	{"id": "rifleman", "cls": Cls.RIFLE, "hp": 100, "arm": 20, "dmg": 18, "cd": 45, "rng": 120, "pen": 40, "hit": 7000,
		"spd": 100, "supp": 4, "ammo": 30, "slots": 4, "sight": 14, "threat": 3, "struct": 400, "flags": F_RANGED},
	{"id": "rider", "cls": Cls.CAVALRY, "hp": 130, "arm": 30, "dmg": 14, "cd": 24, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 200, "supp": 0, "ammo": 0, "slots": 6, "sight": 14, "threat": 3, "struct": 600, "flags": F_CHARGE | F_BIG},
	{"id": "medic", "cls": Cls.MEDIC, "hp": 90, "arm": 20, "dmg": 4, "cd": 30, "rng": 10, "pen": 0, "hit": 7000,
		"spd": 110, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 1, "struct": 200, "flags": F_HEALER},
	{"id": "bandit_thug", "cls": Cls.BLADE, "hp": 100, "arm": 0, "dmg": 15, "cd": 24, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0},
	{"id": "bandit_archer", "cls": Cls.ARCHER, "hp": 80, "arm": 0, "dmg": 8, "cd": 36, "rng": 80, "pen": 5, "hit": 6500,
		"spd": 100, "supp": 2, "ammo": 30, "slots": 4, "sight": 12, "threat": 3, "struct": 300, "flags": F_RANGED},
	{"id": "bandit_sapper", "cls": Cls.BLADE, "hp": 70, "arm": 0, "dmg": 10, "cd": 20, "rng": 10, "pen": 0, "hit": 7500,
		"spd": 95, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 2, "struct": 6000, "flags": F_BREACHER},
	{"id": "bandit_boss", "cls": Cls.BLADE, "hp": 150, "arm": 40, "dmg": 16, "cd": 24, "rng": 15, "pen": 10, "hit": 7500,
		"spd": 95, "supp": 0, "ammo": 0, "slots": 4, "sight": 13, "threat": 3, "struct": 400, "flags": F_LEADER},
	{"id": "bandit_rider", "cls": Cls.CAVALRY, "hp": 120, "arm": 20, "dmg": 13, "cd": 24, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 190, "supp": 0, "ammo": 0, "slots": 6, "sight": 14, "threat": 3, "struct": 600, "flags": F_CHARGE | F_BIG},
	{"id": "brute", "cls": Cls.BEAST, "hp": 220, "arm": 20, "dmg": 18, "cd": 30, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 90, "supp": 0, "ammo": 0, "slots": 8, "sight": 12, "threat": 3, "struct": 3000, "flags": F_NO_ROUT | F_BIG | F_FINISHER},
	{"id": "swarmer", "cls": Cls.SWARM, "hp": 30, "arm": 0, "dmg": 5, "cd": 15, "rng": 10, "pen": 0, "hit": 7500,
		"spd": 140, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 2, "struct": 500, "flags": F_NO_ROUT | F_FINISHER},
	{"id": "gun_turret", "cls": Cls.FIXED, "hp": 250, "arm": 60, "dmg": 10, "cd": 8, "rng": 110, "pen": 20, "hit": 7000,
		"spd": 0, "supp": 6, "ammo": 300, "slots": 8, "sight": 12, "threat": 3, "struct": 300, "flags": F_RANGED | F_FIXED | F_NO_ROUT | F_BIG},
	{"id": "arc_turret", "cls": Cls.FIXED, "hp": 200, "arm": 40, "dmg": 14, "cd": 15, "rng": 70, "pen": 100, "hit": 8000,
		"spd": 0, "supp": 8, "ammo": 0, "slots": 8, "sight": 8, "threat": 3, "struct": 300, "flags": F_RANGED | F_FIXED | F_NO_ROUT | F_BIG},
]
const KIND_COUNT := 16   # == UNITS.size() (checked by tests)

## Structures that are military things but not unit rows (A3 walls.gd stores pieces; these are their stats).
## hp whole hp, arm armour, cover bp given to a unit adjacent behind it, los: blocks sight past the adjacent tile.
const STRUCTS := {
	"palisade": {"hp": 600, "arm": 30, "cover": 5000, "los": false, "elev": 0},
	"stone_wall": {"hp": 800, "arm": 60, "cover": 7500, "los": true, "elev": 0},
	"gate": {"hp": 600, "arm": 50, "cover": 5000, "los": true, "elev": 0},
	"tower": {"hp": 900, "arm": 60, "cover": 7500, "los": false, "elev": 2},
	# army-defences (A3b), appended: stone gate (army-model 6.1) and the gun turret's emplacement piece (hp/arm =
	# the gun_turret UNITS row; the gun itself lives in sim/army/defences.gd).
	"stone_gate": {"hp": 1000, "arm": 70, "cover": 7500, "los": true, "elev": 0},
	"gun_turret": {"hp": 250, "arm": 60, "cover": 5000, "los": false, "elev": 0},
}

# --- Fight rules (exact maths, no dice) -------------------------------------------------------------
## Counter matrix, percent, [attacker class][defender class]. Bounded to COUNTER_MIN..COUNTER_MAX: an edge,
## never an automatic kill. Spears beat cavalry; cavalry beats archers and riflemen; melee beats archers up
## close; archers beat slow infantry at range.
const COUNTER_MIN := 60
const COUNTER_MAX := 180
const COUNTER := [
	# SPEAR BLADE ARCHER RIFLE  CAV MEDIC BEAST SWARM FIXED       <- defender
	[100,   85,   120,   120,  180,  120,  130,  100,   60],   # SPEAR
	[125,  100,   150,   150,   90,  130,  100,  110,   70],   # BLADE
	[130,  120,   100,   100,   70,  110,  100,   80,   60],   # ARCHER
	[130,  130,   110,   100,  120,  110,  110,   90,   70],   # RIFLE
	[ 60,  100,   180,   170,  100,  150,   90,  120,   60],   # CAVALRY
	[100,  100,   100,   100,  100,  100,  100,  100,   60],   # MEDIC
	[100,  100,   120,   120,  100,  120,  100,  100,   80],   # BEAST
	[100,   90,   120,   120,  100,  120,  100,  100,   60],   # SWARM
	[110,  110,   110,   110,  120,  110,  110,  100,  100],   # FIXED
]

const HIT_MIN := 2000            # bp: even a bad shot does real damage (expected value)
const HIT_MAX := 9500
const HIT_CAP_PCT := 30          # no one-shots: one hit takes at most this % of the target's max hp
const MULT_FLOOR := 350          # per mille: counters x armour x situation never drop below 35 % of dmg x hit
const RANK_HIT := 500            # bp per rank
const FALLOFF_HIT := 150         # bp per tile beyond half range (ranged)
const MOVING_HIT := 1000         # ranged vs a moving target
const SUPP_HIT := 2000           # shooter suppressed (>= SUPP_SUPPRESSED)
const REAR_HIT := 1500           # attacker in the target's rear arc
const REAR_PCT := 150            # a blow from behind lands unparried: damage x 150 % (no shield, no guard)
const ELEV_HIT := 1000           # bp per elevation level (shooter above: +, below: -)
const ELEV_RANGE := 2 * SUB      # range per level above the target (ranged)
const ELEV_MELEE_PCT := 85       # melee attacker below the defender: damage x 85 % per level
const AMBUSH_HIT := 2000         # attacker unseen by the target
const AMBUSH_PCT := 150          # first strike from concealment: damage x 150 %
const AMBUSH_SHOCK := 2500       # morale shock to the ambushed squad
const CHARGE_PCT := 150          # cavalry hit after a run-up of CHARGE_RUN SUB
const CHARGE_RUN := 4 * SUB
const CHARGE_SHOCK := 800
const REAR_SHOCK := 800            # squad shock from a fresh blow from behind (once per attack: not while the squad is already flanked)
const SHOCK_NOW_PCT := 60         # share of a new shock that drops current morale at once (the rest via the target)
const SECOND_RANK_REACH := 2 * SUB   # melee reach that strikes past a friend without a slot (spears)
const BRACE_HIT := 1500          # spears standing, cavalry in their front arc: spear +, rider -
const MELEE_FALLBACK_PCT := 30   # a ranged unit in melee contact (or out of ammo) strikes at 30 %
const MELEE_FALLBACK_CD := 24
const MELEE_FALLBACK_RNG := 15   # tenths of a tile
const NIGHT_HIT := 1000          # ranged at night
const STORM_HIT := 1500          # ranged in a storm
const NIGHT_SIGHT_PCT := 60
const STORM_SIGHT_PCT := 70
const FATIGUE_HIT := 2000        # bp at full fatigue (scales linearly)
const WOUND_HIT := [0, 500, 1500]       # bp by wound level (0 = fit, 1 = under 50 % hp, 2 = under 25 %)
const WOUND_SPEED_PCT := [100, 90, 75]
const WOUND_MORALE := [0, 500, 1500]

## Cover in bp, by terrain id (Defs.Terrain order). Applies when the cover tile is adjacent to the target on
## the line from a shooter more than COVER_MIN_DIST away. Buildings give BUILDING_COVER; walls give STRUCTS cover.
const TERRAIN_COVER := [0, 2500, 3500, 0, 0, 0, 0, 1000, 3500, 500, 0, 0, 0, 1000, 1000, 1000]
const BUILDING_COVER := 5000
const COVER_MIN_DIST := 2 * SUB
const RAISED_SEES_OVER := 5000   # a shooter above its target ignores cover up to this (palisade, tree, bush)
const CONCEAL_TERRAIN := [false, true, false, false, false, false, false, true, false, false, false, false, false, true, true, true]
const CONCEAL_DETECT := 3 * SUB  # a concealed unit is only seen this close (unless it fired in the last 5 s)
const REVEAL_TICKS := 150

const SUPP_MAX := 100
const SUPP_SUPPRESSED := 40
const SUPP_PINNED := 80
const SUPP_RADIUS := 2 * SUB
const SUPP_DECAY := 5            # per second (x2 in cover)

# --- Morale (model 4.5) -----------------------------------------------------------------------------
const MORALE_MAX := 10000
const MORALE_BASE := 3000
const MORALE_START := 7000
const LOYALTY_START := 7000
const RANK_MORALE := 800
const COHESION_PER := 250
const COHESION_MAX := 1500
const COHESION_R := 6 * SUB
const LEADER_AURA := 1000
const HERO_AURA := 1500
const AURA_R := 10 * SUB
const CASUALTY_MORALE := 400     # per squad-mate down; decays over 10 s
const CASUALTY_DECAY := 40       # per second
const FLANKED_MORALE := 2500
const TWO_FIRES_SHOCK := 2500    # squad shock when it first finds itself between two fires (as an ambush)
const TWO_FIRES_MORALE := 4000   # every man of a squad caught between two fires (foes in melee before AND behind its line)
const FLANK_SHARE := 4            # squad-mates of flanked men: FLANKED_MORALE x 4 x (share struck from behind), capped
const FLANK_MEMORY := 60         # ticks a rear hit counts as "flanked"
const REAR_NEAR := 2 * SUB       # a foe squad on a line's back counts once its men are this close to the line's men
const OUTNUMBER_MAX := 3000
const OUTNUMBER_DIV := 2          # penalty = (local enemy power / own power - 1) x 10000 / DIV, capped
const FORTIFIED_OUTNUMBER_PCT := 50   # on high ground or next to a wall piece
const LOCAL_R := 8 * SUB
const SUPP_MORALE := 20          # per point of suppression
const NO_AMMO_MORALE := 1000
const HUNGRY_MORALE := 1500
const FATIGUE_MORALE_DIV := 5
const SHOCK_DECAY := 100         # per second
const LEADER_DEATH_SHOCK := 2000
const LEADER_SETTLE := 10 * TPS  # an acting leader (took over when the last fell) counts as THE leader after this
const MORALE_UP := 150           # per second toward target
const MORALE_DOWN := 1000
const WAVER := 4000
const ROUT := 2000
const RALLY := 4500
const CONTAGION := 500
const CONTAGION_R := 5 * SUB
const PINNED_MORALE := 800

const FATIGUE_MAX := 10000
const FATIGUE_MOVE := 300        # per second spent moving (x2 for a charge)
const FATIGUE_FIGHT := 150       # per second fighting
const FATIGUE_REST := 400        # recovered per second at rest

# --- Slicing, ranges, LOD -----------------------------------------------------------------------------
const THINK_SHIFT := 3           # hot units think every 8th tick (u & 7 == tick & 7)
const RETARGET_TICKS := 32       # a unit not yet in range re-checks for a better target this often
const WAIT_RETHINK := 16
const MORALE_TICKS := 30         # morale, fatigue and suppression decay once a second per unit
const GAP_SCAN := 8               # tiles along a wall run searched for an opening before a melee unit breaks it
const STUCK_TICKS := 45          # melee unit blocked this long attacks the wall piece in its way / drops its slot
const GAP_SQUEEZE := 4 * STUCK_TICKS   # a 1-tile gap holds one man; a marcher waiting this long squeezes by
const DOWNED_LIMIT_HARD := 180 * TPS
const AWARE_TICKS := 300
const ENGAGE_MELEE_GAP := 64     # SUB: melee stops this far inside reach
const RANGED_STAND_PCT := 90     # ranged units stop at 90 % of range
const WARM_K := 15               # warm units step every 15 ticks (dt = 15), spread by id
const HOT_RADIUS := 48 * SUB     # squads within this of a focus point run at full detail
const HOT_MAX_UNITS := 600       # past this many hot units the farthest squads go warm (graceful scaling)
const LOD_TICKS := 30            # hot/warm re-classification once a second
const FOCUS_MAX := 4             # camera/watch focus points set by the army_focus command
const LANCHESTER_TICKS := 150    # cold (A4) abstract step

const NS_FX := 0x46580001        # cosmetic hit/miss flashes (view only)

## Formations (A2 lays out slots; A1 applies the effects). Index = Squads.form. all_round: closed ranks, no rear
## arc and every side counts as front (spears braced all round). def_hit: ranged hit on members; def_melee: melee.
enum Form { LINE, COLUMN, TIGHT, LOOSE }
const FORMS := [
	{"id": "line", "spacing": 2, "speed_pct": 100, "att_hit": 0, "def_hit": 0, "coh": 0, "supp_pct": 100, "all_round": 0, "def_melee": 0},
	{"id": "column", "spacing": 1, "speed_pct": 110, "att_hit": -2000, "def_hit": 0, "coh": 0, "supp_pct": 100, "all_round": 0, "def_melee": 0},
	{"id": "tight", "spacing": 1, "speed_pct": 90, "att_hit": 0, "def_hit": -1500, "coh": 1000, "supp_pct": 100, "all_round": 1, "def_melee": -1000},
	{"id": "loose", "spacing": 3, "speed_pct": 100, "att_hit": 0, "def_hit": 0, "coh": -500, "supp_pct": 50, "all_round": 0, "def_melee": 0},
]
enum Stance { HOLD_FIRE, DEFENSIVE, AGGRESSIVE }
## Squad orders run by A1 (A2 adds defend, follow, patrol, garrison and queues on top).
enum Op { IDLE, MOVE, ENGAGE, HOLD, ATTACK, RETREAT }
const OP_NAMES := ["idle", "move", "engage", "hold", "attack", "retreat"]
const LEASH_AGGRESSIVE := 20 * SUB
const SQUAD_MAX := 12

static var _kind_index := {}

static func kind_index(id: String) -> int:
	if _kind_index.is_empty():
		for i in UNITS.size():
			_kind_index[UNITS[i].id] = i
	return int(_kind_index.get(id, -1))

## True when factions a and b fight each other. Two player factions never do (until stage 6 war); stage 6
## diplomacy replaces this table.
static func hostile(a: int, b: int) -> bool:
	return a != b and not (is_player(a) and is_player(b))

## True for a player's faction: PLAYER (pid 0) or PLAYER_FAC_BASE + pid - 1 for pids 1..5.
static func is_player(f: int) -> bool:
	return f == Faction.PLAYER or (f >= PLAYER_FAC_BASE and f < PLAYER_FAC_BASE + PLAYERS_MAX - 1)

## The army faction of player pid (== Player.faction_of).
static func player_faction(pid: int) -> int:
	return Faction.PLAYER if pid == 0 else PLAYER_FAC_BASE + pid - 1

## The pid owning faction f, -1 for a non-player faction.
static func faction_pid(f: int) -> int:
	if f == Faction.PLAYER:
		return 0
	return f - PLAYER_FAC_BASE + 1 if f >= PLAYER_FAC_BASE and f < PLAYER_FAC_BASE + PLAYERS_MAX - 1 else -1

## Counter multiplier (percent) for attacker class a vs defender class d, bounded.
static func counter(a: int, d: int) -> int:
	return clampi(int(COUNTER[a][d]), COUNTER_MIN, COUNTER_MAX)

## Cosmetic hash for the view (hit/miss sparks). Never read by the sim.
static func ihash(ns: int, a: int, b: int, c: int) -> int:
	var h := (ns ^ (a * 0x27d4eb2d) ^ (b * 0x165667b1) ^ (c * 0x61c88647)) & 0x7fffffff
	h = ((h ^ (h >> 15)) * 0x2c1b3c6d) & 0x7fffffff
	return (h ^ (h >> 12)) & 0x7fffffff

## Integer square root (floor), for the rare exact distance.
static func isqrt(n: int) -> int:
	if n <= 0:
		return 0
	var x := n
	var y := (x + 1) >> 1
	while y < x:
		x = y
		y = (x + n / x) >> 1
	return x
