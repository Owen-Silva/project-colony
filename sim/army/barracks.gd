extends RefCounted
## Barracks rules (stage 5, army wave 1 lane army-barracks / A4): recruit classes, tick-based training, ranks,
## refusal strings and the pop floor. Pure tables and static functions; the colony-side state (who is drafted,
## their kept colonist dicts, training stamps) lives in sim/colony_army.gd, which calls these.
## Determinism: integers only, no RNG, no wall clock, no Dictionary-order dependence.
##
## HOOKS FOR WAVE 1 (army-wire-b applies these; files fenced from this lane: sim/sim.gd, sim/commands.gd,
## sim/colony.gd, sim/army/army.gd, sim/army/army_defs.gd, sim/defs.gd). `CA` = preload("res://sim/colony_army.gd").
##  B1 commands.gd constructors (PLAYER scope; add "recruit": PLAYER, "discharge": PLAYER to SCOPE):
##       static func recruit(t: int, barracks: int, cls: String, n: int) -> Dictionary:
##           return {"type": "recruit",   # wire lane adds this constructor and its SCOPE row together
##           	"tick": t, "barracks": barracks, "cls": cls, "n": n}
##       static func discharge(t: int, ids: Array, squad: int = -1) -> Dictionary:
##           return {"type": "discharge",   # wire lane adds this constructor and its SCOPE row together
##           	"tick": t, "ids": ids, "squad": squad}
##     Structural check (no colony needed): `Barracks.validate(cmd) -> String` ("" = ok), usable in the
##     commands.gd validator. Fields: barracks = building id (int), cls = a CLASSES id ("militia", "guard",
##     "swordsman", "archer", "rifleman", "rider", "medic"), n = 1..RECRUIT_MAX_PER_CMD (a per-command bound, NOT
##     an army cap: Owen, no army cap); discharge: ids = army unit ids (any count) or squad >= 0 = every soldier
##     of this colony in that squad.
##  B2 sim.gd _apply(), next to the "army_order" branch (`colony` and `_acting` are the sender's):
##       "recruit":
##           var e: String = CA.cmd_recruit(colony, army, cmd, _acting, tick)
##           if e != "": event("Can't recruit: %s." % e, _acting)
##       "discharge":
##           var e: String = CA.cmd_discharge(colony, army, cmd, _acting)
##           if e != "": event("Can't discharge: %s." % e, _acting)
##     Refusals (all from this file): E_FIELDS, E_CLASS, E_COUNT, E_BARRACKS, E_TECH, E_FLOOR, E_NO_WORKER,
##     E_NOT_SOLDIER, E_NONE. Recruit and discharge are all-or-nothing (a refusal changes nothing).
##  B3 sim.gd step(), right after `army.tick(self)`, for each player colony c:
##       if c.mil != null: CA.tick(c, army, tick)
##     Zero cost when unused (c.mil stays null until the first recruit and returns to null when the last soldier
##     leaves); with recruits it returns at once until the next graduation tick (one int compare).
##  B4 army.gd: soldiers who die in battle must leave the colony's pop. Add `var on_dead := Callable()` and, in
##     `_die(u, by, cause)` BEFORE `free_row(u)`: `if on_dead.is_valid(): on_dead.call(u, faction[u], cause)`.
##     Sim (in _reset_survival after creating the army): `army.on_dead = _on_army_dead` with
##       func _on_army_dead(u: int, fac: int, cause: String) -> void:
##           var p := AD.faction_pid(fac)
##           if p >= 0: CA.on_unit_dead(<colony of pid p>, u, cause)
##     (discharge and garrison hand-offs erase or re-key the record before army.kill, so kill() is a no-op here).
##     A lane that swaps a soldier's row (garrison) calls `CA.rekey(colony, u_old, u_new)` after spawning the new
##     row and before killing the old one.
##     wire-b8: the watchtower garrison keeps the soldier's row (St.GARRISON on the same id, CommandsArmy.garrison_in /
##     garrison_out), so it needs no rekey: the record stays keyed by u through in and out. CA.rekey stays for any
##     later lane that does swap rows.
##  B5 colony.gd (one-liners; `const ColonyArmy = preload("res://sim/colony_army.gd")`):
##     - field: `var mil = null   # ColonyArmy (lane army-barracks); null = no soldiers ever / none left`
##     - population(): `return agents.size() + (0 if mil == null else mil.count())`   (pop still counts soldiers)
##     - growth_rate(): `var pop := population()` instead of `agents.size()` (soldiers take beds and food)
##     - idle_count() and every labour loop stay as they are: a soldier is not in `agents`, so the labour pool,
##       job picks, hauling, eating and economy loops never see them (economy tests unchanged).
##     - to_dict(): `if mil != null and not mil.is_empty(): out["mil"] = mil.to_dict()`
##     - from_dict(d0, ...): `mil = ColonyArmy.load_from(d0.get("mil", {}))` (absent = null; old saves load)
##     - canonical_keys(): `if mil != null and not mil.is_empty(): k.append("mil")` (before k.sort());
##       canonical_part(): `"mil": v = mil.to_dict() if mil != null and not mil.is_empty() else null`
##       (canonical() is JSON of to_dict(), so the colony hash covers it; peace hashes unchanged).
##     If the Sim hashes a packed array instead, append `colony.mil.canonical()` only when mil is non-empty.
##  B6 army.spawn call (inside CA.recruit; no edit needed): `army.spawn(CLASSES[ci].unit, AD.player_faction(pid),
##     agent.x, agent.y, squad)`; the squad is the colony's auto squad of the class group (melee / ranged / medic),
##     a new `army.squads.create(faction)` once it holds SQUAD_SIZE.
##  B7 data rows for sim/defs.gd (defences lane): building kind KIND "barracks": 3x3, cost 20 logs + 20 stone +
##     10 planks, hp 500, "beds": 12 (counts in housing_capacity()), tech "drill" when that tech exists. Until the
##     kind exists every recruit is refused with E_BARRACKS. Optional ArmyDefs rows: RANK_XP / TRAIN_XP (this file
##     keeps its own copy; morale.gd hard-codes the same 60 / 200 / 500 thresholds).

const Defs = preload("res://sim/defs.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Arms = preload("res://sim/army/arms.gd")

const KIND := "barracks"

## Recruit classes. Index = the saved class id. unit = AD.UNITS id; group 0 melee, 1 ranged, 2 medic (auto squads);
## tech "" = no requirement yet (the army techs drill / armourer / archery / firearms / field_medicine are not in
## sim/tech.gd yet; the tune lane fills these when they land).
const CLASSES := [
	{"id": "militia", "unit": "militia", "group": 0, "tech": ""},
	{"id": "guard", "unit": "guard", "group": 0, "tech": ""},
	{"id": "swordsman", "unit": "swordsman", "group": 0, "tech": ""},
	{"id": "archer", "unit": "archer", "group": 1, "tech": ""},
	{"id": "rifleman", "unit": "rifleman", "group": 1, "tech": ""},
	{"id": "rider", "unit": "rider", "group": 0, "tech": ""},
	{"id": "medic", "unit": "medic", "group": 2, "tech": ""},
	# v0.2.1 lane L5 (army-modern 3.5, 6.1): append only (index = saved class id). "crew" rows (guns and vehicles)
	# draft `crew` citizens per piece; "depot" rows train at the vehicle depot instead of a barracks.
	{"id": "axeman", "unit": "axeman", "group": 0, "tech": ""},
	{"id": "crossbowman", "unit": "crossbowman", "group": 1, "tech": ""},
	{"id": "rifler", "unit": "rifler", "group": 1, "tech": ""},
	{"id": "dragoon", "unit": "dragoon", "group": 0, "tech": ""},
	{"id": "grenadier", "unit": "grenadier", "group": 1, "tech": ""},
	{"id": "trooper", "unit": "trooper", "group": 1, "tech": ""},
	{"id": "machine_gunner", "unit": "machine_gunner", "group": 1, "tech": ""},
	{"id": "sniper", "unit": "sniper", "group": 1, "tech": ""},
	{"id": "rocket_soldier", "unit": "rocket_soldier", "group": 1, "tech": ""},
	{"id": "engineer", "unit": "engineer", "group": 2, "tech": ""},
	{"id": "cannon", "unit": "cannon", "group": 1, "tech": "", "crew": true},
	{"id": "mortar", "unit": "mortar", "group": 1, "tech": "", "crew": true},
	{"id": "artillery", "unit": "artillery", "group": 1, "tech": "", "crew": true},
	{"id": "armored_car", "unit": "armored_car", "group": 3, "tech": "", "crew": true, "depot": true},
	{"id": "apc", "unit": "apc", "group": 3, "tech": "", "crew": true, "depot": true},
	{"id": "light_tank", "unit": "light_tank", "group": 3, "tech": "", "crew": true, "depot": true},
	{"id": "heavy_tank", "unit": "heavy_tank", "group": 3, "tech": "", "crew": true, "depot": true},
	{"id": "sp_artillery", "unit": "sp_artillery", "group": 3, "tech": "", "crew": true, "depot": true},
	# navy-n5 (navy-air-plan 2.3): append only. "port" rows train at a finished transport port of the colony or of one
	# of its outposts instead of the vehicle depot (no naval base building): warships at a dock or harbour (a destroyer
	# only at a harbour, as Heavy shipbuilding says), planes at an airport. Tech gates = N1's NAVY_NODES rules.
	{"id": "patrol_boat", "unit": "patrol_boat", "group": 4, "tech": "naval_yards", "crew": true, "depot": true, "port": ["dock", "harbour"]},
	{"id": "landing_craft", "unit": "landing_craft", "group": 4, "tech": "naval_yards", "crew": true, "depot": true, "port": ["dock", "harbour"]},
	{"id": "destroyer", "unit": "destroyer", "group": 4, "tech": "shipbuilding_heavy", "crew": true, "depot": true, "port": ["harbour"]},
	{"id": "scout_plane", "unit": "scout_plane", "group": 5, "tech": "radar_aa", "crew": true, "depot": true, "port": ["airport"]},
	{"id": "fighter", "unit": "fighter", "group": 5, "tech": "radar_aa", "crew": true, "depot": true, "port": ["airport"]},
	{"id": "bomber", "unit": "bomber", "group": 5, "tech": "radar_aa", "crew": true, "depot": true, "port": ["airport"]},
	{"id": "air_transport", "unit": "air_transport", "group": 5, "tech": "radar_aa", "crew": true, "depot": true, "port": ["airport"]},
]
const GROUPS := 3                          # foot auto squads (melee, ranged, medic); saved "sq" always has these 3
const G_VEH := 3                           # L5: the vehicle auto squad (saved as a 4th "sq" entry only once used)
const G_SHIP := 4                          # navy-n5: the warship auto squad (saved as a 5th "sq" entry once used)
const G_AIR := 5                           # navy-n5: the plane auto squad (N3; planes do not recruit yet)
const G_COUNT := 6                         # auto squad slots a saved "sq" may hold
## navy-n5: THE air switch. false = every plane class is refused with E_AIR; navy-n3 flipped it (planes recruit at airports).
const AIR_RECRUIT := true
const SQUAD_SIZE := 12                     # an auto squad per 12 recruits of a group (army-model 3.4)

const TRAIN_DAYS := 3
const TRAIN_TICKS := TRAIN_DAYS * Defs.DAY_TICKS
const RETRAIN_TICKS := 1 * Defs.DAY_TICKS         # L5 (army-modern 3.5): retraining takes 1 day
const CREW_TICKS := 2 * Defs.DAY_TICKS            # L5 (army-modern 6.1): a gun / vehicle crew trains 2 days
const LOADOUT_MAX := 12                           # L5: squad loadout slots (one class id each)
const BAIL_HP_PCT := 30                           # L5 (6.1): bailed-out crew come out at 30 % hp
const DEPOT_KIND := "vehicle_depot"
const RANK_XP := [0, 60, 200, 500]          # == morale.gd thresholds: recruit, regular, veteran, elite
const RANK_NAMES := ["recruit", "regular", "veteran", "elite"]
const RANK_MAX := 3
const TRAIN_XP := 60                        # graduating = regular
const KILL_XP := 10                         # == combat.gd / army.gd per kill

const DISCHARGE_MAX := 64                  # per command, as RETRAIN_MAX (the screen sends one squad, 12 at most)
const RECRUIT_MAX_PER_CMD := 50             # per command only; there is NO army cap (Owen)
const WORK_FLOOR_MIN := 4                   # the colony always keeps this many able workers
const WORK_FLOOR_PCT := 0                   # plus this share of pop (0 = none; tune lane knob)

const E_FIELDS := "bad recruit order"
const E_CLASS := "unknown soldier class"
const E_COUNT := "recruit 1 to 50 at a time"    # == RECRUIT_MAX_PER_CMD
const E_BARRACKS := "that is not a finished barracks of yours"
const E_TECH := "needs the %s tech"
const E_FLOOR := "too few workers would be left (the colony keeps %d)"
const E_NO_WORKER := "no free adult to recruit"
const E_NOT_SOLDIER := "that is not one of your soldiers"
const E_NONE := "nobody to discharge"
const E_MANY := "too many soldiers"                  # (as for retrain)
const E_ARMS := "needs %d %s (%d in the armoury)"     # L5 (army-modern 3.5): no kit in the armoury
const E_DEPOT := "that is not a finished vehicle depot of yours"
const E_AIR := "Air force comes later"                       # navy-n5: planes while AIR_RECRUIT is false
const E_PORT := "that is not a %s of yours"                  # navy-n5: "dock or harbour" / "harbour" / "airport"
const E_PORT_BUILD := "that %s is not finished yet"          # navy-n5: the port still a building site
const E_PORT_WATER := "that port has no open water to launch from"
const E_PORT_OPEN := "that %s is not open for planes yet"          # navy-n10: no port id (unregistered / unbound)
const E_PORT_FULL := "that %s has no free berth (%d of %d taken)"   # navy-n10: its berths (DT.PORT_BERTHS) all hold planes
const E_FUEL := "needs %d fuel at that port (%d there)"      # navy-n5: the first tanks, from the port's store
const E_RETRAIN := "can only retrain within the same arm or to a later era"
const E_LOADOUT := "a loadout holds up to 12 known foot classes"

static func cls_index(id: String) -> int:
	for i in CLASSES.size():
		if CLASSES[i].id == id:
			return i
	return -1

static func group_of(ci: int) -> int:
	return int(CLASSES[ci].group)

## Rank 0..3 from integer xp (time under fire + KILL_XP per kill).
static func rank_of(xp: int) -> int:
	var r := 0
	for i in range(1, RANK_XP.size()):
		if xp >= int(RANK_XP[i]):
			r = i
	return r

static func rank_for(xp_time: int, kills: int) -> int:
	return rank_of(xp_time + kills * KILL_XP)

## Graduation tick for a recruit stamped at t0; speed_pct 200 = a training yard (x2).
static func train_end(t0: int, speed_pct: int = 100) -> int:
	return t0 + TRAIN_TICKS * 100 / maxi(1, speed_pct)

## Training progress in per mille (0..1000) at `now`; 1000 once graduated (grad < 0).
static func train_permille(t0: int, grad: int, now: int) -> int:
	if grad < 0 or grad <= t0:
		return 1000
	return clampi((now - t0) * 1000 / (grad - t0), 0, 1000)

## Able workers the colony must keep after a recruit.
static func work_floor(pop: int) -> int:
	return maxi(WORK_FLOOR_MIN, pop * WORK_FLOOR_PCT / 100)

## L5: true for a gun / vehicle class (drafts AD crew citizens per piece), and for one trained at the depot.
static func is_crewed(ci: int) -> bool:
	return bool(CLASSES[ci].get("crew", false))

static func is_depot_cls(ci: int) -> bool:
	return bool(CLASSES[ci].get("depot", false))

static func is_depot(b) -> bool:
	return b != null and b is Dictionary and String(b.get("kind", "")) == DEPOT_KIND and bool(b.get("done", false))

## navy-n5: the building kinds class ci trains at: [] = a barracks, ["vehicle_depot"], ["dock", "harbour"],
## ["harbour"] or ["airport"].
static func depot_kinds(ci: int) -> Array:
	if not is_depot_cls(ci):
		return []
	return CLASSES[ci].get("port", [DEPOT_KIND])

## navy-n5: a class trained at a transport port (ships, planes); the UI's vehicle list wants is_depot_cls and not this.
static func is_port_cls(ci: int) -> bool:
	return CLASSES[ci].has("port")

static func is_ship_cls(ci: int) -> bool:
	var k := AD.kind_index(String(CLASSES[ci].unit))
	return k >= 0 and int(AD.UNITS[k].get("mover", 0)) == AD.Mover.SHIP

static func is_air_cls(ci: int) -> bool:
	var k := AD.kind_index(String(CLASSES[ci].unit))
	return k >= 0 and int(AD.UNITS[k].get("mover", 0)) == AD.Mover.FLY

## navy-n5: "" when b is a finished building class ci trains at, else the refusal (wrong building, or not finished).
static func depot_refusal(ci: int, b) -> String:
	var ks := depot_kinds(ci)
	if not is_port_cls(ci):
		return "" if is_depot(b) else E_DEPOT
	var kind := String(b.get("kind", "")) if b != null and b is Dictionary else ""
	if not ks.has(kind):
		return E_PORT % " or ".join(PackedStringArray(ks))
	if not bool(b.get("done", false)):
		return E_PORT_BUILD % kind
	return ""

## navy-n5: FUEL goods one ship / plane of class ci takes from its port's store (its first tank, rounded up; 0 = none).
static func fuel_goods_of_cls(ci: int, per_good: int) -> int:
	var k := AD.kind_index(String(CLASSES[ci].unit))
	var f := 0 if k < 0 else int(AD.UNITS[k].get("fuelmax", 0))
	return 0 if f <= 0 else (f + per_good - 1) / maxi(1, per_good)

## L5: the arms ids one soldier of class ci carries (AD "kit" column; [] for militia, medic, engineer).
static func kit_of_cls(ci: int) -> Array:
	var k := AD.kind_index(String(CLASSES[ci].unit))
	return [] if k < 0 else AD.kit_of(k)

## L5: citizens one recruit of class ci takes (the AD "crew" column for guns and vehicles, else 1).
static func crew_of_cls(ci: int) -> int:
	if not is_crewed(ci):
		return 1
	var k := AD.kind_index(String(CLASSES[ci].unit))
	return 1 if k < 0 else maxi(1, int(AD.UNITS[k].get("crew", 1)))

static func era_of_cls(ci: int) -> int:
	var k := AD.kind_index(String(CLASSES[ci].unit))
	return 0 if k < 0 else AD.era_of(k)

## L5: an arms id as the refusal text spells it ("machine gun", "arrows").
static func arms_word(item: int, n: int = 1) -> String:
	var w := String(Arms.item_name(item)).to_lower().replace("_", " ")
	if n != 1 and not w.ends_with("s"):
		w += "s"
	return w

static func is_barracks(b) -> bool:
	return b != null and b is Dictionary and String(b.get("kind", "")) == KIND and bool(b.get("done", false))

## Structural check of a recruit / discharge command (no colony needed). "" = ok.
static func validate(cmd: Dictionary) -> String:
	match String(cmd.get("type", "")):
		"recruit":
			if not _is_num(cmd.get("barracks")) or not _is_num(cmd.get("n")) or typeof(cmd.get("cls")) != TYPE_STRING:
				return E_FIELDS
			if cls_index(String(cmd.cls)) < 0:
				return E_CLASS
			var n := int(cmd.n)
			if n < 1 or n > RECRUIT_MAX_PER_CMD:
				return E_COUNT
			return ""
		"discharge":
			var ids = cmd.get("ids", [])
			if not ids is Array:
				return E_NONE
			if ids.size() > DISCHARGE_MAX:
				return E_MANY
			for v in ids:
				if not _is_num(v):
					return E_NOT_SOLDIER
			if ids.is_empty() and int(cmd.get("squad", -1)) < 0:
				return E_NONE
			return ""
	return E_FIELDS

static func _is_num(v) -> bool:
	return typeof(v) == TYPE_INT or (typeof(v) == TYPE_FLOAT and float(int(v)) == v)
