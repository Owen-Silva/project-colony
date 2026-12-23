extends RefCounted
## Unit rows as a structure of arrays (model 5.1): one PackedInt32Array per field, indexed by unit id u.
## Soldiers, enemies, beasts and emplacements share the rows. No Dictionary per unit, no floats.
## Ids are reused lowest-first, so the free list is a pure function of which rows are live (save/load safe).
## Other lanes spawn and kill through Army.spawn / Army.kill (they also link the spatial hash and the squad);
## alloc/free here only manage rows. Field meanings: ARMY_CONTRACT.md "Unit fields".

const AD = preload("res://sim/army/army_defs.gd")
const PlanetRules = preload("res://sim/space/planet_rules.gd")
const NO_FEET := AD.F_FIXED | AD.F_VEHICLE | AD.F_WHEELS | AD.F_NAVAL | AD.F_AIRBORNE   # not walkers: gravity leaves them alone

## Saved and hashed fields, in save order. Every one is a PackedInt32Array member below.
const FIELDS := ["kind", "faction", "squad", "cls", "flags", "dom", "x", "y", "gx", "gy", "face",
	"hp", "hpf", "hpmax", "arm", "dmg", "cdmax", "rng", "pen", "hitb", "spd", "sps", "slots", "sight", "threat", "strc",
	"state", "target", "ready", "morale", "supp", "ammo", "ammomax", "xp", "rank", "loyalty", "fat", "mvt",
	"aware", "fired", "flank_t", "down_t", "slot", "mmask", "stuck", "los_ok", "los_a", "los_b", "run", "lod",
	"wait_t", "elev", "conc", "tk", "brk", "spe", "stand", "closing",
	# v0.2.1 (army-modern 7.2 / 9.2, lane L7), appended: every one is 0 on a foot soldier, so old saves (no such
	# columns) load as 0 and rows whose new fields are all 0 hash exactly as before (rows_canonical's tail).
	"fuel", "fuelmax", "mover", "crew", "qual", "vwp",
	# navy-n3, appended: a plane's home airport (port id); 0 on everything else, hashed in its own tail (base != 0)
	"base"]
## FIELDS before v0.2.1: rows_canonical hashes these per row; the appended ones go in a tail (only rows with any set).
const FIELDS_V020 := 58
const FIELDS_NEW := ["fuel", "fuelmax", "mover", "crew", "qual", "vwp", "base"]

var walk_pct := 100        # derived (lane planet-rules): how fast feet are on this planet, set when the army gets its world
var n := 0                 # high-water mark: rows 0..n-1 exist (live or free)
var live := 0              # rows not FREE
var cap := 0
var free_ids := PackedInt32Array()   # free row ids, sorted DESCENDING (pop_back = lowest id)

# Identity and stats (stats are copied from ArmyDefs.UNITS at spawn; A5 gear may change them per unit).
var kind := PackedInt32Array()      # index into ArmyDefs.UNITS
var faction := PackedInt32Array()
var squad := PackedInt32Array()     # squad id, -1 none
var cls := PackedInt32Array()       # ArmyDefs.Cls
var flags := PackedInt32Array()     # ArmyDefs.F_*
var dom := PackedInt32Array()       # ArmyDefs.Domain
var x := PackedInt32Array()         # SUB, x in [0, WORLD_W_SUB)
var y := PackedInt32Array()
var gx := PackedInt32Array()        # move goal (SUB), used by MOVE / ROUT
var gy := PackedInt32Array()
var face := PackedInt32Array()      # facing octant 0..7 (0 = east, 2 = south, counter-clockwise on screen y-down)
var hp := PackedInt32Array()        # milli-hp
var hpf := PackedInt32Array()       # damage remainder, 1/1024 milli-hp (so remainders never lose hp)
var hpmax := PackedInt32Array()     # milli-hp
var arm := PackedInt32Array()
var dmg := PackedInt32Array()       # whole hp per hit
## Derived (never saved): a row's morale strength (hp >> 10) x dmg x TPS / max(cd, 1), valid while hp == strh
## (dmg and cdmax are fixed for a row's life; alloc invalidates, a load starts empty, hp > 0 never matches 0).
var strv := PackedInt64Array()
var strh := PackedInt32Array()
var cdmax := PackedInt32Array()     # ticks between hits
var rng := PackedInt32Array()       # reach in SUB
var pen := PackedInt32Array()
var hitb := PackedInt32Array()      # base hit bp
var spd := PackedInt32Array()       # SUB per tick
var sps := PackedInt32Array()       # suppression per shot
var slots := PackedInt32Array()     # melee slots on this unit
var sight := PackedInt32Array()     # SUB
var threat := PackedInt32Array()
var strc := PackedInt32Array()      # per-mille damage vs structures
# Dynamic state.
var state := PackedInt32Array()     # ArmyDefs.St
var target := PackedInt32Array()    # unit id, -1 none, -2 the hero
var ready := PackedInt32Array()     # tick the next hit is allowed
var morale := PackedInt32Array()    # 0..10000
var supp := PackedInt32Array()      # 0..100
var ammo := PackedInt32Array()      # rounds
var ammomax := PackedInt32Array()
var xp := PackedInt32Array()
var rank := PackedInt32Array()      # 0..3
var loyalty := PackedInt32Array()   # 0..10000
var fat := PackedInt32Array()       # fatigue 0..10000
var mvt := PackedInt32Array()       # ticks moved since the last 1 Hz update
var aware := PackedInt32Array()     # tick until which the unit is alert (ambush rule)
var fired := PackedInt32Array()     # tick of its last attack (reveals a concealed unit)
var flank_t := PackedInt32Array()   # tick of the last hit from its rear arc
var down_t := PackedInt32Array()    # tick it went down (DOWNED)
var slot := PackedInt32Array()      # melee slot index held on its target, -1 none
var mmask := PackedInt32Array()     # bitmask of melee slots taken on this unit
var stuck := PackedInt32Array()     # ticks without progress toward its goal
var los_ok := PackedInt32Array()    # cached line of sight to target: 1 yes, 0 no
var los_a := PackedInt32Array()     # own tile key when los_ok was computed
var los_b := PackedInt32Array()     # target tile key when los_ok was computed
var run := PackedInt32Array()       # SUB run since the last hit (cavalry charge)
var lod := PackedInt32Array()       # ArmyDefs.Lod (copied from the squad once a second)
var wait_t := PackedInt32Array()    # tick of the next re-think while waiting for a melee slot / retarget
var elev := PackedInt32Array()      # elevation level of its tile (cached on tile change)
var conc := PackedInt32Array()      # 1 if its tile conceals it (forest, bush, crops)
var tk := PackedInt32Array()        # its tile key (cached on tile change)
var brk := PackedInt32Array()       # wall tile key it is breaking, -1 none
var spe := PackedInt32Array()       # effective speed SUB/tick (wounds, fatigue, formation; updated once a second)
var stand := PackedInt32Array()     # 1 = standing in reach of its target (skips the per-tick check while cooling down)
var closing := PackedInt32Array()   # 1 = WARM, closing in on its target: acts every tick until its next warm step
# v0.2.1 vehicles (lane L7; sim/army/vehicles.gd). All 0 for foot soldiers.
var fuel := PackedInt32Array()      # fuel points left (F_VEHICLE with fuelmax > 0 burns 1 wheeled / 2 tracked per tile)
var fuelmax := PackedInt32Array()   # from the row; 0 = never burns (bandit technical, every non-vehicle)
var mover := PackedInt32Array()     # ArmyDefs.Mover: 0 foot, 1 wheeled, 2 tracked (picks the nav cost profile)
var crew := PackedInt32Array()      # soldiers inside (F_CREW); they bail out when it dies (vehicles.gd bail-out records)
var qual := PackedInt32Array()      # arms grade 0..2 (army-modern 3.4; set by barracks at enlist, read by combat)
var vwp := PackedInt32Array()       # vehicle path follow: 1 + waypoint index into its owner's path, 0 = none
                                    # (navy-n3: a plane's mission, air.gd: op | phase << 4; 0 = parked / none)
var base := PackedInt32Array()      # navy-n3: a plane's home airport (transport port id), set at recruit; 0 = none
## Swimming (v0.2.0). Outside FIELDS so a save / hash with nobody swimming is unchanged: `air` is saved and hashed
## only when some row's is non-zero (Army.to_dict / canonical); `swm` and `wet` are derived.
var swm := PackedInt32Array()       # 1 = this kind swims (AD.can_swim: foot, riders, bandits; never beasts or wheels)
var wet := PackedInt32Array()       # 1 = standing in water (cached on tile change)
var air := PackedInt32Array()       # breath used, in 1/BREATH_REFILL_TICKS ticks (0 = full; >= ARMY_BREATH_TICKS * REFILL = empty)

func _grow(want: int) -> void:
	if want <= cap:
		return
	var c := maxi(64, cap)
	while c < want:
		c *= 2
	for f in FIELDS:
		var a: PackedInt32Array = get(f)
		a.resize(c)
	strv.resize(c)
	strh.resize(c)
	swm.resize(c)
	wet.resize(c)
	air.resize(c)
	cap = c

## A fresh row for `kind` (index into ArmyDefs.UNITS) at SUB position (px, py). Lowest free id first.
func alloc(k: int, fac: int, px: int, py: int) -> int:
	var u: int
	if free_ids.size() > 0:
		u = free_ids[free_ids.size() - 1]
		free_ids.resize(free_ids.size() - 1)
	else:
		u = n
		n += 1
		_grow(n)
	var row: Dictionary = AD.UNITS[k]
	kind[u] = k; faction[u] = fac; squad[u] = -1; cls[u] = int(row.cls); flags[u] = int(row.flags)
	strh[u] = -1
	dom[u] = AD.Domain.LAND
	x[u] = px; y[u] = py; gx[u] = px; gy[u] = py; face[u] = 0
	hpmax[u] = int(row.hp) * AD.MILLI; hp[u] = hpmax[u]; hpf[u] = 0
	arm[u] = int(row.arm); dmg[u] = int(row.dmg); cdmax[u] = int(row.cd)
	rng[u] = int(row.rng) * AD.SUB / 10; pen[u] = int(row.pen); hitb[u] = int(row.hit)
	spd[u] = AD.BASE_SPEED * int(row.spd) / 100; spe[u] = spd[u]; sps[u] = int(row.supp); slots[u] = int(row.slots)
	sight[u] = int(row.sight) * AD.SUB; threat[u] = int(row.threat); strc[u] = int(row.struct)
	state[u] = AD.St.IDLE; target[u] = -1; ready[u] = 0
	morale[u] = AD.MORALE_MAX if (int(row.flags) & AD.F_NO_ROUT) != 0 else AD.MORALE_START
	supp[u] = 0; ammomax[u] = int(row.ammo); ammo[u] = ammomax[u]
	xp[u] = 0; rank[u] = 0; loyalty[u] = AD.LOYALTY_START; fat[u] = 0; mvt[u] = 0
	aware[u] = 0; fired[u] = -AD.REVEAL_TICKS - 1; flank_t[u] = -AD.FLANK_MEMORY - 1; down_t[u] = 0
	slot[u] = -1; mmask[u] = 0; stuck[u] = 0; los_ok[u] = 0; los_a[u] = -1; los_b[u] = -1; run[u] = 0
	lod[u] = AD.Lod.HOT; stand[u] = 0; closing[u] = 0; wait_t[u] = 0; elev[u] = 0; conc[u] = 0; tk[u] = -1; brk[u] = -1
	fuelmax[u] = int(row.fuelmax) if (int(row.flags) & AD.F_VEHICLE) != 0 else 0
	fuel[u] = fuelmax[u]; mover[u] = int(row.mover); crew[u] = int(row.crew); qual[u] = 0; vwp[u] = 0; base[u] = 0
	if walk_pct != 100 and mover[u] == AD.Mover.FOOT and (flags[u] & NO_FEET) == 0:
		spd[u] = PlanetRules.part(spd[u], walk_pct)   # lane planet-rules: gravity
		spe[u] = spd[u]
	swm[u] = 1 if AD.can_swim(cls[u], fac, flags[u]) else 0; wet[u] = 0; air[u] = 0
	live += 1
	return u

## Release row u (callers unlink it from the hash, the squad and any target first).
func free_row(u: int) -> void:
	if u < 0 or u >= n or state[u] == AD.St.FREE:
		return
	state[u] = AD.St.FREE
	target[u] = -1
	squad[u] = -1
	live -= 1
	# insert keeping DESCENDING order
	var i := free_ids.size()
	free_ids.resize(i + 1)
	while i > 0 and free_ids[i - 1] < u:
		free_ids[i] = free_ids[i - 1]
		i -= 1
	free_ids[i] = u

func is_live(u: int) -> bool:
	return u >= 0 and u < n and state[u] != AD.St.FREE

## Live rows (any state but FREE) whose position lies in the tile rect (x wraps the short way).
func alive_in_rect(r: Rect2i) -> PackedInt32Array:
	var out := PackedInt32Array()
	var x0 := r.position.x * AD.SUB
	var y0 := r.position.y * AD.SUB
	var w := r.size.x * AD.SUB
	var h := r.size.y * AD.SUB
	for u in n:
		if state[u] == AD.St.FREE:
			continue
		var dx := posmod(x[u] - x0, AD.Defs.WORLD_W_SUB)
		if dx < w and y[u] >= y0 and y[u] < y0 + h:
			out.append(u)
	return out

## Wound level for the view and the rules: 0 fit, 1 under 50 % hp, 2 under 25 %.
func wound(u: int) -> int:
	var h := hp[u] * 4
	if h < hpmax[u]:
		return 2
	if h < hpmax[u] * 2:
		return 1
	return 0

# --- Save / hash ----------------------------------------------------------------------------------------

## Live rows only: {"n": high-water, "f": [field names], "rows": [[id, f0, f1, ...], ...]} (ids ascending).
func rows_to_dict() -> Dictionary:
	var rows: Array = []
	for u in n:
		if state[u] == AD.St.FREE:
			continue
		var r := [u]
		for f in FIELDS:
			r.append(int(get(f)[u]))
		rows.append(r)
	return {"n": n, "f": FIELDS.duplicate(), "rows": rows}

func rows_from_dict(d: Dictionary) -> void:
	n = 0
	live = 0
	cap = 0
	free_ids = PackedInt32Array()
	for f in FIELDS:
		set(f, PackedInt32Array())
	strv = PackedInt64Array()
	strh = PackedInt32Array()
	swm = PackedInt32Array()
	wet = PackedInt32Array()
	air = PackedInt32Array()
	var hn := int(d.get("n", 0))
	_grow(maxi(hn, 1))
	n = hn
	for u in n:
		state[u] = AD.St.FREE
	var names: Array = d.get("f", FIELDS)
	var col := {}
	for i in names.size():
		col[String(names[i])] = i + 1
	for r in d.get("rows", []):
		var u := int(r[0])
		for f in FIELDS:
			var a: PackedInt32Array = get(f)
			a[u] = int(r[int(col[f])]) if col.has(f) and int(col[f]) < r.size() else 0
		if state[u] != AD.St.FREE:
			live += 1
			if not col.has("mover"):
				# a pre-v0.2.1 save: vehicle / crew stats from the unit table (full tank); foot rows stay all 0
				var row: Dictionary = AD.UNITS[kind[u]]
				fuelmax[u] = int(row.fuelmax) if (int(row.flags) & AD.F_VEHICLE) != 0 else 0
				fuel[u] = fuelmax[u]
				mover[u] = int(row.mover)
				crew[u] = int(row.crew)
	for u in range(n - 1, -1, -1):
		if state[u] == AD.St.FREE:
			free_ids.append(u)

## Deterministic summary for Sim.state_array (live rows, every saved field). The v0.2.0 fields go per row as
## before; the fields appended in v0.2.1 follow as a tail of [marker, rows, (id, fields...) ...] holding only rows
## with any of them non-zero, and no tail at all when there is none (an army without vehicles hashes as before).
func rows_canonical() -> PackedInt32Array:
	var out := PackedInt32Array()
	out.append(n)
	for u in n:
		if state[u] == AD.St.FREE:
			continue
		out.append(u)
		for i in FIELDS_V020:
			out.append(get(FIELDS[i])[u])
	var k := 0
	var at := out.size()
	for u in n:
		if state[u] == AD.St.FREE or (fuel[u] | fuelmax[u] | mover[u] | crew[u] | qual[u] | vwp[u]) == 0:
			continue
		if k == 0:
			out.append(-4000)
			out.append(0)
		k += 1
		out.append(u)
		out.append(fuel[u]); out.append(fuelmax[u]); out.append(mover[u]); out.append(crew[u]); out.append(qual[u]); out.append(vwp[u])
	if k > 0:
		out[at + 1] = k
	# navy-n3: planes' home airports, only rows with one (a world without planes hashes as before)
	k = 0
	at = out.size()
	for u in n:
		if state[u] == AD.St.FREE or base[u] == 0:
			continue
		if k == 0:
			out.append(-4010)
			out.append(0)
		k += 1
		out.append(u)
		out.append(base[u])
	if k > 0:
		out[at + 1] = k
	return out
