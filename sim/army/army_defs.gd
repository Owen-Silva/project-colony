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
## v0.2.1 (army-modern 4) appends ARMOR 9, ARTY 10, AT 11. Navy/air N1 appends SHIP 12 and PLANE 13 (CLS_COUNT
## sizes the flat counter table in combat.gd, which strides by it for every class; old (a, d) pairs read the same).
enum Cls { SPEAR, BLADE, ARCHER, RIFLE, CAVALRY, MEDIC, BEAST, SWARM, FIXED, ARMOR, ARTY, AT, SHIP, PLANE }
const CLS_COUNT := 14
const CLIMBERS := [Cls.SPEAR, Cls.BLADE, Cls.ARCHER, Cls.RIFLE, Cls.MEDIC]   # who may stand in a tower or bunker (the wall card and garrison_in)
const CLS_NAMES := ["spear", "blade", "archer", "rifle", "cavalry", "medic", "beast", "swarm", "fixed", "armor", "arty", "at",
	"ship", "plane"]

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
# v0.2.1 (army-modern 4), appended at the next free bits. F_BIG (4) already exists and is reused by vehicles.
const F_SPLASH := 512        # shots land as a pending impact and hit up to SPLASH_MAX targets in its "splash" radius
const F_INDIRECT := 1024     # fires at a tile without line of sight (needs a spotter: any friendly unit aware of it)
const F_VEHICLE := 2048      # never healed by medics, never routs, burns fuel (fuelmax 0 = never burns: bandits)
const F_CREW := 4096         # has "crew" soldiers inside (bail out when it dies)
const F_REPAIR := 8192       # repairs F_VEHICLE units (the medic code path with the filter flipped)
const F_AA := 16384          # may fire at PLANE units (navy/air N1: destroyer, fighter; read from N3 on)

## Eras (army-modern 3.1: worked out from techs, never saved). Row column "era".
const ERA_COUNT := 3         # 0 hand-made, 1 gunpowder, 2 modern
## Row column "mover" (army-modern 7.2): the nav cost profile.
## Navy/air N1 appends SHIP 3 (water tiles only) and FLY 4 (ignores terrain). Definitions only: no ship or plane
## row spawns until N2/N3 wire them (vehicles.gd's path key packs the mover in 2 bits; FLY needs a wider field).
enum Mover { FOOT, WHEELED, TRACKED, SHIP, FLY }

## Arms ids, frozen by army-modern 3.2 (ids 0-27, save-stable; navy/air N1 appends 28-34). The source of truth is the Arms enum in
## sim/army/arms.gd (lane L4); this local copy only spells the "kit" columns below (army_defs never preloads
## arms.gd). Must stay equal to arms.gd's ids.
enum Arm {
	SPEAR, SWORD, AXE, SHIELD, BOW, CROSSBOW,                                # 0-5 era 0
	MUSKET, RIFLE, PISTOL, GRENADE, CANNON, MORTAR,                          # 6-11 era 1
	ASSAULT_RIFLE, MACHINE_GUN, SNIPER_RIFLE, ROCKET_LAUNCHER, ARTILLERY_GUN, LANDMINE,   # 12-17 era 2
	ARROWS, SHOT, SHELLS, CARTRIDGES, ROCKETS,                               # 18-22 ammo
	ARMORED_CAR, APC, LIGHT_TANK, HEAVY_TANK, SP_ARTILLERY,                  # 23-27 vehicles
	HULL_LIGHT, HULL_HEAVY, NAVAL_GUN, ENGINE_MARINE,                        # 28-31 navy parts (N1)
	AIRFRAME, AERO_ENGINE, BOMB_RACK,                                        # 32-34 air parts (N1)
}
const ARMS_COUNT := 35
const KIT_MAX := 3           # a row's "kit" lists at most 3 arms ids (recruit validation reads at most 3 entries)

## Arms quality (army-modern 3.4), by grade 0 Standard, 1 Fine, 2 Superior (stored on the unit as "qual").
## QUAL_HIT is added to the hit chance in bp (like RANK_HIT); QUAL_DMG scales damage and QUAL_HP_VEH scales a
## vehicle's max hp, both as bp on top of 10000 (v x (10000 + bp) / 10000). Vehicles take QUAL_HP_VEH instead of
## the hit and damage bonus.
const QUAL_GRADES := 3
const QUAL_HIT := [0, 300, 600]
const QUAL_DMG := [0, 500, 1000]
const QUAL_HP_VEH := [0, 500, 1000]

## Splash (army-modern 7.3): a row's "splash" is its radius in tenths of a tile (like rng; SUB at spawn), capped
## at SPLASH_R_MAX; one impact hits at most SPLASH_MAX targets, in ascending id order.
const SPLASH_MAX := 8
const SPLASH_R_MAX := 2 * SUB
const F_WHEELS := 32768      # (v0.2.0 swim, was 512 there; no v0.2.0 row set it) wagons, guns, anything on wheels
                             # or tracks: never swims (crosses water only on a steel bridge deck, vehicles.gd)
## Navy/air N1, appended at the next free bits (no current code path reads them; N2-N4 wire them).
const F_NAVAL := 65536       # a ship: moves on water tiles only (Mover.SHIP), Domain.SEA
const F_AIRBORNE := 131072   # a plane: flies (Mover.FLY), Domain.AIR; only F_AA rows and other planes hit it
const F_SHORE_FIRE := 262144 # a ship gun that may bombard land tiles within range
const F_LANDING := 524288    # carries "carry" soldiers and may unload them onto a beach tile
const F_ASM_BOMB := 1048576  # drops bombs on a tile below it (bomber): splash, no line of sight needed

## Swimming: foot soldiers, riders and bandits swim; beasts, swarms, emplacements and wheels don't. v0.2.1: nor
## vehicles (F_VEHICLE) or crewed weapons (F_CREW: cannon, mortar, artillery and every vehicle).
static func can_swim(cls: int, faction: int, flags: int) -> bool:
	if faction == Faction.BEAST or (flags & (F_FIXED | F_WHEELS | F_VEHICLE | F_CREW)) != 0:
		return false
	return cls != Cls.BEAST and cls != Cls.SWARM and cls != Cls.FIXED and cls != Cls.ARMOR

## Level of detail (Units.lod, Squads.lod). See ARMY_CONTRACT "LOD".
enum Lod { HOT, WARM, COLD }

# --- Unit table -------------------------------------------------------------------------------------
## hp (whole hp) and arm (armour) define every military thing. dmg per hit (whole hp), cd ticks between hits,
## rng tenths of a tile, pen armour penetration, hit base hit chance in bp (expected value, never rolled),
## spd percent of BASE_SPEED, supp suppression per shot, ammo rounds carried (0 = none needed), slots melee
## slots on it, sight tiles, threat for target picks, struct per-mille damage vs walls/structures.
## v0.2.1 columns (army-modern 4; every row has them): era 0..2; kit up to KIT_MAX arms ids (enum Arm, army-modern
## 3.2; militia's is empty, 12 E); crew soldiers inside (F_CREW); fuelmax fuel points (F_VEHICLE; 0 = never burns);
## splash radius in tenths of a tile (F_SPLASH); mover (enum Mover); carry soldiers it can carry (apc).
const BASE_SPEED := Defs.COLONIST_SPEED     # 24 SUB/tick = 2.8 tiles/s
const UNITS := [
	{"id": "militia", "cls": Cls.SPEAR, "hp": 100, "arm": 20, "dmg": 11, "cd": 24, "rng": 20, "pen": 0, "hit": 7500,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "guard", "cls": Cls.BLADE, "hp": 110, "arm": 60, "dmg": 15, "cd": 20, "rng": 15, "pen": 10, "hit": 7500,
		"spd": 90, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0,
		"era": 0, "kit": [Arm.SPEAR, Arm.SHIELD], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "swordsman", "cls": Cls.BLADE, "hp": 100, "arm": 20, "dmg": 13, "cd": 22, "rng": 15, "pen": 5, "hit": 7500,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0,
		"era": 0, "kit": [Arm.SWORD], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "archer", "cls": Cls.ARCHER, "hp": 90, "arm": 20, "dmg": 9, "cd": 36, "rng": 90, "pen": 10, "hit": 6500,
		"spd": 100, "supp": 2, "ammo": 30, "slots": 4, "sight": 13, "threat": 3, "struct": 300, "flags": F_RANGED,
		"era": 0, "kit": [Arm.BOW, Arm.ARROWS], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "rifleman", "cls": Cls.RIFLE, "hp": 100, "arm": 20, "dmg": 18, "cd": 45, "rng": 120, "pen": 40, "hit": 7000,
		"spd": 100, "supp": 4, "ammo": 30, "slots": 4, "sight": 14, "threat": 3, "struct": 400, "flags": F_RANGED,
		"era": 1, "kit": [Arm.MUSKET, Arm.SHOT], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "rider", "cls": Cls.CAVALRY, "hp": 130, "arm": 30, "dmg": 14, "cd": 24, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 200, "supp": 0, "ammo": 0, "slots": 6, "sight": 14, "threat": 3, "struct": 600, "flags": F_CHARGE | F_BIG,
		"era": 0, "kit": [Arm.SPEAR], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "medic", "cls": Cls.MEDIC, "hp": 90, "arm": 20, "dmg": 4, "cd": 30, "rng": 10, "pen": 0, "hit": 7000,
		"spd": 110, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 1, "struct": 200, "flags": F_HEALER,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_thug", "cls": Cls.BLADE, "hp": 100, "arm": 0, "dmg": 15, "cd": 24, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 400, "flags": 0,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_archer", "cls": Cls.ARCHER, "hp": 80, "arm": 0, "dmg": 8, "cd": 36, "rng": 80, "pen": 5, "hit": 6500,
		"spd": 100, "supp": 2, "ammo": 30, "slots": 4, "sight": 12, "threat": 3, "struct": 300, "flags": F_RANGED,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_sapper", "cls": Cls.BLADE, "hp": 70, "arm": 0, "dmg": 10, "cd": 20, "rng": 10, "pen": 0, "hit": 7500,
		"spd": 95, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 2, "struct": 6000, "flags": F_BREACHER,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_boss", "cls": Cls.BLADE, "hp": 150, "arm": 40, "dmg": 16, "cd": 24, "rng": 15, "pen": 10, "hit": 7500,
		"spd": 95, "supp": 0, "ammo": 0, "slots": 4, "sight": 13, "threat": 3, "struct": 400, "flags": F_LEADER,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_rider", "cls": Cls.CAVALRY, "hp": 120, "arm": 20, "dmg": 13, "cd": 24, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 190, "supp": 0, "ammo": 0, "slots": 6, "sight": 14, "threat": 3, "struct": 600, "flags": F_CHARGE | F_BIG,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "brute", "cls": Cls.BEAST, "hp": 220, "arm": 20, "dmg": 18, "cd": 30, "rng": 15, "pen": 0, "hit": 7500,
		"spd": 90, "supp": 0, "ammo": 0, "slots": 8, "sight": 12, "threat": 3, "struct": 3000, "flags": F_NO_ROUT | F_BIG | F_FINISHER,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "swarmer", "cls": Cls.SWARM, "hp": 30, "arm": 0, "dmg": 5, "cd": 15, "rng": 10, "pen": 0, "hit": 7500,
		"spd": 140, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 2, "struct": 500, "flags": F_NO_ROUT | F_FINISHER,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "gun_turret", "cls": Cls.FIXED, "hp": 250, "arm": 60, "dmg": 10, "cd": 8, "rng": 110, "pen": 20, "hit": 7000,
		"spd": 0, "supp": 6, "ammo": 300, "slots": 8, "sight": 12, "threat": 3, "struct": 300, "flags": F_RANGED | F_FIXED | F_NO_ROUT | F_BIG,
		"era": 1, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "arc_turret", "cls": Cls.FIXED, "hp": 200, "arm": 40, "dmg": 14, "cd": 15, "rng": 70, "pen": 100, "hit": 8000,
		"spd": 0, "supp": 8, "ammo": 0, "slots": 8, "sight": 8, "threat": 3, "struct": 300, "flags": F_RANGED | F_FIXED | F_NO_ROUT | F_BIG,
		"era": 0, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	# --- v0.2.1, appended (army-modern 4). Old kind ids 0-15 unchanged. Era 0, hand-made:
	{"id": "axeman", "cls": Cls.BLADE, "hp": 100, "arm": 20, "dmg": 15, "cd": 26, "rng": 15, "pen": 20, "hit": 7000,
		"spd": 100, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 3, "struct": 1200, "flags": 0,
		"era": 0, "kit": [Arm.AXE], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "crossbowman", "cls": Cls.ARCHER, "hp": 90, "arm": 20, "dmg": 14, "cd": 54, "rng": 100, "pen": 50, "hit": 7000,
		"spd": 95, "supp": 2, "ammo": 20, "slots": 4, "sight": 13, "threat": 3, "struct": 400, "flags": F_RANGED,
		"era": 0, "kit": [Arm.CROSSBOW, Arm.ARROWS], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	# Era 1, gunpowder (rifleman above is the era 1 "Musketeer"):
	{"id": "rifler", "cls": Cls.RIFLE, "hp": 100, "arm": 20, "dmg": 22, "cd": 50, "rng": 160, "pen": 50, "hit": 7500,
		"spd": 100, "supp": 4, "ammo": 30, "slots": 4, "sight": 15, "threat": 3, "struct": 400, "flags": F_RANGED,
		"era": 1, "kit": [Arm.RIFLE, Arm.SHOT], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "dragoon", "cls": Cls.CAVALRY, "hp": 130, "arm": 30, "dmg": 16, "cd": 30, "rng": 50, "pen": 30, "hit": 7000,
		"spd": 190, "supp": 2, "ammo": 12, "slots": 4, "sight": 14, "threat": 4, "struct": 400, "flags": F_RANGED | F_CHARGE | F_BIG,
		"era": 1, "kit": [Arm.PISTOL, Arm.SWORD, Arm.SHOT], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "grenadier", "cls": Cls.RIFLE, "hp": 100, "arm": 30, "dmg": 30, "cd": 120, "rng": 50, "pen": 30, "hit": 6500,
		"spd": 100, "supp": 10, "ammo": 6, "slots": 4, "sight": 12, "threat": 4, "struct": 3000, "flags": F_RANGED | F_SPLASH | F_BREACHER,
		"era": 1, "kit": [Arm.GRENADE], "crew": 0, "fuelmax": 0, "splash": 10, "mover": 0, "carry": 0},
	{"id": "cannon", "cls": Cls.ARTY, "hp": 300, "arm": 40, "dmg": 70, "cd": 180, "rng": 220, "pen": 80, "hit": 6000,
		"spd": 50, "supp": 20, "ammo": 20, "slots": 4, "sight": 16, "threat": 6, "struct": 5000, "flags": F_RANGED | F_SPLASH | F_BIG | F_CREW,
		"era": 1, "kit": [Arm.CANNON, Arm.SHELLS], "crew": 3, "fuelmax": 0, "splash": 10, "mover": 0, "carry": 0},
	{"id": "mortar", "cls": Cls.ARTY, "hp": 150, "arm": 20, "dmg": 50, "cd": 210, "rng": 260, "pen": 40, "hit": 5500,
		"spd": 70, "supp": 25, "ammo": 15, "slots": 4, "sight": 12, "threat": 5, "struct": 3000, "flags": F_RANGED | F_SPLASH | F_INDIRECT | F_CREW,
		"era": 1, "kit": [Arm.MORTAR, Arm.SHELLS], "crew": 2, "fuelmax": 0, "splash": 15, "mover": 0, "carry": 0},
	# Era 2, modern (machine_gunner: one strike = one burst; engineer spends PARTS, repairs and lays landmines):
	{"id": "trooper", "cls": Cls.RIFLE, "hp": 110, "arm": 40, "dmg": 20, "cd": 20, "rng": 150, "pen": 70, "hit": 7500,
		"spd": 105, "supp": 6, "ammo": 120, "slots": 4, "sight": 15, "threat": 4, "struct": 400, "flags": F_RANGED,
		"era": 2, "kit": [Arm.ASSAULT_RIFLE, Arm.CARTRIDGES], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "machine_gunner", "cls": Cls.RIFLE, "hp": 110, "arm": 40, "dmg": 30, "cd": 15, "rng": 180, "pen": 60, "hit": 6000,
		"spd": 85, "supp": 15, "ammo": 400, "slots": 4, "sight": 15, "threat": 5, "struct": 400, "flags": F_RANGED,
		"era": 2, "kit": [Arm.MACHINE_GUN, Arm.CARTRIDGES], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "sniper", "cls": Cls.RIFLE, "hp": 90, "arm": 20, "dmg": 90, "cd": 120, "rng": 260, "pen": 120, "hit": 9000,
		"spd": 95, "supp": 10, "ammo": 20, "slots": 4, "sight": 26, "threat": 4, "struct": 400, "flags": F_RANGED,
		"era": 2, "kit": [Arm.SNIPER_RIFLE, Arm.CARTRIDGES], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "rocket_soldier", "cls": Cls.AT, "hp": 100, "arm": 30, "dmg": 250, "cd": 150, "rng": 140, "pen": 220, "hit": 6000,
		"spd": 95, "supp": 10, "ammo": 4, "slots": 4, "sight": 15, "threat": 6, "struct": 5000, "flags": F_RANGED | F_SPLASH,
		"era": 2, "kit": [Arm.ROCKET_LAUNCHER, Arm.ROCKETS], "crew": 0, "fuelmax": 0, "splash": 5, "mover": 0, "carry": 0},
	{"id": "engineer", "cls": Cls.MEDIC, "hp": 100, "arm": 30, "dmg": 6, "cd": 30, "rng": 10, "pen": 0, "hit": 7000,
		"spd": 105, "supp": 0, "ammo": 0, "slots": 4, "sight": 12, "threat": 2, "struct": 2000, "flags": F_REPAIR,
		"era": 2, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "artillery", "cls": Cls.ARTY, "hp": 400, "arm": 60, "dmg": 120, "cd": 240, "rng": 300, "pen": 150, "hit": 5500,
		"spd": 40, "supp": 30, "ammo": 30, "slots": 4, "sight": 14, "threat": 8, "struct": 8000, "flags": F_RANGED | F_SPLASH | F_INDIRECT | F_BIG | F_CREW,
		"era": 2, "kit": [Arm.ARTILLERY_GUN, Arm.SHELLS], "crew": 4, "fuelmax": 0, "splash": 20, "mover": 0, "carry": 0},
	{"id": "armored_car", "cls": Cls.ARMOR, "hp": 900, "arm": 120, "dmg": 30, "cd": 15, "rng": 160, "pen": 60, "hit": 6500,
		"spd": 220, "supp": 12, "ammo": 300, "slots": 4, "sight": 18, "threat": 8, "struct": 2000, "flags": F_RANGED | F_VEHICLE | F_CREW | F_BIG | F_NO_ROUT,
		"era": 2, "kit": [Arm.ARMORED_CAR, Arm.CARTRIDGES], "crew": 2, "fuelmax": 400, "splash": 0, "mover": 1, "carry": 0, "board": 4},
	{"id": "apc", "cls": Cls.ARMOR, "hp": 1000, "arm": 140, "dmg": 20, "cd": 15, "rng": 140, "pen": 50, "hit": 6000,
		"spd": 180, "supp": 10, "ammo": 300, "slots": 4, "sight": 16, "threat": 7, "struct": 2000, "flags": F_RANGED | F_VEHICLE | F_CREW | F_BIG | F_NO_ROUT,
		"era": 2, "kit": [Arm.APC, Arm.CARTRIDGES], "crew": 2, "fuelmax": 400, "splash": 0, "mover": 1, "carry": 8, "board": 4},
	{"id": "light_tank", "cls": Cls.ARMOR, "hp": 1600, "arm": 170, "dmg": 80, "cd": 60, "rng": 180, "pen": 160, "hit": 7000,
		"spd": 160, "supp": 20, "ammo": 60, "slots": 4, "sight": 18, "threat": 10, "struct": 6000, "flags": F_RANGED | F_VEHICLE | F_CREW | F_BIG | F_NO_ROUT | F_SPLASH,
		"era": 2, "kit": [Arm.LIGHT_TANK, Arm.SHELLS], "crew": 3, "fuelmax": 500, "splash": 8, "mover": 2, "carry": 0, "board": 6},
	{"id": "heavy_tank", "cls": Cls.ARMOR, "hp": 3000, "arm": 220, "dmg": 130, "cd": 75, "rng": 200, "pen": 220, "hit": 7000,
		"spd": 100, "supp": 30, "ammo": 50, "slots": 4, "sight": 18, "threat": 14, "struct": 10000, "flags": F_RANGED | F_VEHICLE | F_CREW | F_BIG | F_NO_ROUT | F_SPLASH,
		"era": 2, "kit": [Arm.HEAVY_TANK, Arm.SHELLS], "crew": 4, "fuelmax": 600, "splash": 10, "mover": 2, "carry": 0},
	{"id": "sp_artillery", "cls": Cls.ARTY, "hp": 1200, "arm": 120, "dmg": 140, "cd": 240, "rng": 320, "pen": 160, "hit": 5500,
		"spd": 130, "supp": 35, "ammo": 30, "slots": 4, "sight": 16, "threat": 12, "struct": 9000, "flags": F_RANGED | F_VEHICLE | F_CREW | F_BIG | F_NO_ROUT | F_SPLASH | F_INDIRECT,
		"era": 2, "kit": [Arm.SP_ARTILLERY, Arm.SHELLS], "crew": 3, "fuelmax": 500, "splash": 20, "mover": 2, "carry": 0},
	# Bandits by era (no kit: bandits never draw from an armoury; bandit_technical burns no fuel, fuelmax 0):
	{"id": "bandit_musket", "cls": Cls.RIFLE, "hp": 90, "arm": 0, "dmg": 16, "cd": 50, "rng": 110, "pen": 30, "hit": 6000,
		"spd": 100, "supp": 3, "ammo": 20, "slots": 4, "sight": 13, "threat": 3, "struct": 400, "flags": F_RANGED,
		"era": 1, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_bomber", "cls": Cls.RIFLE, "hp": 80, "arm": 0, "dmg": 25, "cd": 120, "rng": 40, "pen": 20, "hit": 6000,
		"spd": 105, "supp": 8, "ammo": 4, "slots": 4, "sight": 12, "threat": 3, "struct": 4000, "flags": F_RANGED | F_SPLASH | F_BREACHER,
		"era": 1, "kit": [], "crew": 0, "fuelmax": 0, "splash": 8, "mover": 0, "carry": 0},
	{"id": "bandit_gunner", "cls": Cls.RIFLE, "hp": 100, "arm": 20, "dmg": 25, "cd": 15, "rng": 160, "pen": 50, "hit": 5500,
		"spd": 90, "supp": 12, "ammo": 200, "slots": 4, "sight": 14, "threat": 4, "struct": 400, "flags": F_RANGED,
		"era": 2, "kit": [], "crew": 0, "fuelmax": 0, "splash": 0, "mover": 0, "carry": 0},
	{"id": "bandit_technical", "cls": Cls.ARMOR, "hp": 700, "arm": 80, "dmg": 25, "cd": 15, "rng": 150, "pen": 50, "hit": 6000,
		"spd": 210, "supp": 10, "ammo": 200, "slots": 4, "sight": 16, "threat": 8, "struct": 1500, "flags": F_RANGED | F_VEHICLE | F_BIG | F_LEADER,
		"era": 2, "kit": [], "crew": 2, "fuelmax": 0, "splash": 0, "mover": 1, "carry": 0},
	# navy-af: plane hp cut to 0.3x (scout 500->150, fighter 800->240, bomber 1500->450, transport 1800->540) so a
	# plane fight ends inside the tank: a duel in ~200 ticks, an AA gun / destroyer downs or drives off a fighter in ~300.
	# Navy/air N1 (navy-air-plan 2.1), appended: ids 38-44. Definitions only: barracks has no SHIP/PLANE class, so
	# none of these is recruitable yet (N5 adds them); combat, movers and art read them from N2-N4 on.
	{"id": "patrol_boat", "cls": Cls.SHIP, "hp": 1400, "arm": 70, "dmg": 16, "cd": 12, "rng": 150, "pen": 30, "hit": 6500,
		"spd": 260, "supp": 4, "ammo": 400, "slots": 4, "sight": 20, "threat": 6, "struct": 1500, "flags": F_RANGED | F_VEHICLE | F_CREW | F_NAVAL | F_NO_ROUT,
		"era": 2, "kit": [Arm.HULL_LIGHT, Arm.ENGINE_MARINE, Arm.CARTRIDGES], "crew": 4, "fuelmax": 600, "splash": 0, "mover": Mover.SHIP, "carry": 0},
	{"id": "destroyer", "cls": Cls.SHIP, "hp": 5200, "arm": 190, "dmg": 60, "cd": 24, "rng": 360, "pen": 90, "hit": 5500,
		"spd": 190, "supp": 6, "ammo": 120, "slots": 8, "sight": 24, "threat": 14, "struct": 4000, "flags": F_RANGED | F_VEHICLE | F_CREW | F_NAVAL | F_NO_ROUT | F_BIG | F_SPLASH | F_SHORE_FIRE | F_AA,
		"era": 2, "kit": [Arm.HULL_HEAVY, Arm.NAVAL_GUN, Arm.ENGINE_MARINE], "crew": 8, "fuelmax": 900, "splash": 12, "mover": Mover.SHIP, "carry": 0},
	{"id": "landing_craft", "cls": Cls.SHIP, "hp": 2200, "arm": 90, "dmg": 0, "cd": 0, "rng": 0, "pen": 0, "hit": 0,
		"spd": 220, "supp": 0, "ammo": 0, "slots": 4, "sight": 14, "threat": 4, "struct": 2000, "flags": F_VEHICLE | F_CREW | F_NAVAL | F_LANDING | F_NO_ROUT,
		"era": 2, "kit": [Arm.HULL_LIGHT, Arm.ENGINE_MARINE], "crew": 2, "fuelmax": 500, "splash": 0, "mover": Mover.SHIP, "carry": 12},
	{"id": "scout_plane", "cls": Cls.PLANE, "hp": 150, "arm": 20, "dmg": 8, "cd": 10, "rng": 110, "pen": 10, "hit": 5000,
		"spd": 700, "supp": 2, "ammo": 200, "slots": 4, "sight": 40, "threat": 3, "struct": 400, "flags": F_RANGED | F_VEHICLE | F_CREW | F_AIRBORNE | F_NO_ROUT,
		"era": 2, "kit": [Arm.AIRFRAME, Arm.AERO_ENGINE], "crew": 1, "fuelmax": 700, "splash": 0, "mover": Mover.FLY, "carry": 0, "vision": 48},
	{"id": "fighter", "cls": Cls.PLANE, "hp": 240, "arm": 30, "dmg": 22, "cd": 8, "rng": 180, "pen": 40, "hit": 7000,
		"spd": 820, "supp": 4, "ammo": 300, "slots": 4, "sight": 30, "threat": 8, "struct": 600, "flags": F_RANGED | F_VEHICLE | F_CREW | F_AIRBORNE | F_NO_ROUT | F_AA,
		"era": 2, "kit": [Arm.AIRFRAME, Arm.AERO_ENGINE, Arm.CARTRIDGES], "crew": 1, "fuelmax": 600, "splash": 0, "mover": Mover.FLY, "carry": 0, "vision": 32},
	{"id": "bomber", "cls": Cls.PLANE, "hp": 450, "arm": 40, "dmg": 120, "cd": 40, "rng": 40, "pen": 70, "hit": 6000,
		"spd": 560, "supp": 30, "ammo": 6, "slots": 4, "sight": 22, "threat": 12, "struct": 1000, "flags": F_VEHICLE | F_CREW | F_AIRBORNE | F_SPLASH | F_ASM_BOMB | F_NO_ROUT,
		"era": 2, "kit": [Arm.AIRFRAME, Arm.AERO_ENGINE, Arm.BOMB_RACK], "crew": 3, "fuelmax": 800, "splash": 20, "mover": Mover.FLY, "carry": 0, "vision": 28},
	{"id": "air_transport", "cls": Cls.PLANE, "hp": 540, "arm": 30, "dmg": 0, "cd": 0, "rng": 0, "pen": 0, "hit": 0,
		"spd": 480, "supp": 0, "ammo": 0, "slots": 4, "sight": 20, "threat": 3, "struct": 1200, "flags": F_VEHICLE | F_CREW | F_AIRBORNE | F_NO_ROUT,
		"era": 2, "kit": [Arm.AIRFRAME, Arm.AERO_ENGINE], "crew": 2, "fuelmax": 900, "splash": 0, "mover": Mover.FLY, "carry": 8, "vision": 24},
]
const KIND_COUNT := 45   # == UNITS.size() (checked by tests); 16 before v0.2.1, 38 before navy/air N1
const KIND_COUNT_V021 := 38   # kinds 0..37 are the v0.2.1 land rows (save-stable ids); 38..44 navy/air
const KIND_COUNT_V020 := 16   # kinds 0..15 are the v0.2.0 rows (save-stable ids)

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
## v0.2.1 (army-modern 5): 9 x 9 grew to 12 x 12, append only. The first 9 cells of the old rows are unchanged;
## the ARMOR/ARTY/AT columns and rows are appended. combat.gd flattens it as CTR[a * CLS_COUNT + d], so every old
## (a, d) pair still reads the same value. Tanks beat infantry and gun crews; rockets and AT guns beat tanks;
## infantry beat rockets up close; artillery beats walls, turrets and packed infantry; fast armour and cavalry
## overrun artillery.
## Navy/air N1: 12 x 12 grew to 14 x 14 the same way (old 144 cells unchanged; SHIP/PLANE columns and rows
## appended). vs SHIP: guns and rockets that can reach a hull do well (arty 130, AT 120, riflemen 100), hand
## weapons poorly. vs PLANE: only riflemen and emplacements (AA) have any real answer (90-100), everything else
## floors at 60. The SHIP row is flat 100 except vs armour (70) and planes (60). The PLANE row is the average of
## the scout, fighter and bomber rows of navy-air-plan 2.4 (the transport has no gun), rounded to 5: per-kind
## air-to-air and bombing edges come from F_AA / F_ASM_BOMB in N3, not from this one row.
const COUNTER := [
	# SPEAR BLADE ARCHER RIFLE  CAV MEDIC BEAST SWARM FIXED ARMOR ARTY  AT  SHIP PLANE  <- defender
	[100,   85,   120,   120,  180,  120,  130,  100,   60,   60, 140, 110,  80,  60],   # SPEAR
	[125,  100,   150,   150,   90,  130,  100,  110,   70,   60, 150, 120,  80,  60],   # BLADE
	[130,  120,   100,   100,   70,  110,  100,   80,   60,   60, 110, 100,  90,  70],   # ARCHER
	[130,  130,   110,   100,  120,  110,  110,   90,   70,   70, 120, 110, 100,  90],   # RIFLE
	[ 60,  100,   180,   170,  100,  150,   90,  120,   60,   60, 160, 130,  70,  60],   # CAVALRY
	[100,  100,   100,   100,  100,  100,  100,  100,   60,   60, 100, 100,  80,  60],   # MEDIC
	[100,  100,   120,   120,  100,  120,  100,  100,   80,   80, 120, 110,  80,  60],   # BEAST
	[100,   90,   120,   120,  100,  120,  100,  100,   60,   60, 120, 110,  80,  60],   # SWARM
	[110,  110,   110,   110,  120,  110,  110,  100,  100,  110, 110, 110, 100, 100],   # FIXED
	[140,  140,   140,   130,  150,  120,  130,  160,  130,  100, 150,  90, 100,  60],   # ARMOR
	[120,  120,   130,   130,  110,  120,  110,  150,  170,   80, 110, 120, 130,  60],   # ARTY
	[ 70,   70,    80,    80,  120,   80,  120,   60,  150,  180, 120,  90, 120,  60],   # AT
	[100,  100,   100,   100,  100,  100,  100,  100,  100,   70, 100, 100, 100,  60],   # SHIP
	[110,  110,   110,   110,  110,  110,  105,  105,   95,   85, 105, 100, 100, 100],   # PLANE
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
const MORALE_TICKS := 30         # morale, fatigue and suppression decay once a second per unit (the rate unit)
const MORALE_K := 2              # v021-ladder4: a row's morale_tick runs every MORALE_K seconds (secs = MORALE_K)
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
enum Op { IDLE, MOVE, ENGAGE, HOLD, ATTACK, RETREAT, FIRE_AREA }   # FIRE_AREA (v0.2.1 L6): indirect guns shell a tile
const OP_NAMES := ["idle", "move", "engage", "hold", "attack", "retreat", "fire_area"]
const LEASH_AGGRESSIVE := 20 * SUB
const SQUAD_MAX := 12

static var _kind_index := {}

## navy-n10 g: a flying plane's fog vision in tiles (the "vision" key, plane rows of UNITS only: scouts farthest, then
## fighters, bombers, transports; all past explore.ARMY_VISION = 14, which ground units and parked planes keep). 0 = none.
static func air_vision(k: int) -> int:
	return int((UNITS[k] as Dictionary).get("vision", 0))

static func kind_index(id: String) -> int:
	if _kind_index.is_empty():
		for i in UNITS.size():
			_kind_index[UNITS[i].id] = i
	return int(_kind_index.get(id, -1))

## True when factions a and b fight each other by default. Bandits and beasts fight everybody. Players and civilizations
## start at peace with each other: a war between two players is relations.gd's, one with a civ is diplo.gd's (civs-c1).
static func hostile(a: int, b: int) -> bool:
	return a != b and not ((is_player(a) or civ_of(a) >= 0) and (is_player(b) or civ_of(b) >= 0))

const CIVS_MAX := 10                 # civ ids 0..9 = factions CIV_FIRST + id

## The civ id (0..CIVS_MAX - 1) owning faction f, -1 for any other faction.
static func civ_of(f: int) -> int:
	return f - Faction.CIV_FIRST if f >= Faction.CIV_FIRST and f < Faction.CIV_FIRST + CIVS_MAX else -1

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

## v0.2.1 row columns read by kind id (army-modern 4). A missing column reads 0 (rows saved by name, 9.3).
static func era_of(k: int) -> int:
	return int(UNITS[k].get("era", 0))

static func kit_of(k: int) -> Array:
	return UNITS[k].get("kit", [])

## Quality bonus in bp for grade q (clamped to 0..QUAL_GRADES - 1) from one of QUAL_HIT, QUAL_DMG, QUAL_HP_VEH.
static func qual_bp(table: Array, q: int) -> int:
	return int(table[clampi(q, 0, QUAL_GRADES - 1)])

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
