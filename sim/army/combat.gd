extends "res://sim/army/units.gd"
## Combat maths (model 5.2-5.6), exact and integer: every attack deals its EXPECTED damage (hit chance x
## damage x counters x armour x situation), never a roll. Damage carries a 1/1024 milli-hp remainder per
## target, so remainders never lose hp. No one-shots: one hit takes at most HIT_CAP_PCT of max hp, and the
## combined multiplier never falls under MULT_FLOOR, so a weaker unit always does real damage back.
## This file extends units.gd and army.gd extends the morale layer on top: one object owns the rows, so the
## hot loops read them as members (a call into another object costs ~0.3 us per array read in GDScript).

const Defs = preload("res://sim/defs.gd")
const Los = preload("res://sim/army/los.gd")
const Sun = preload("res://sim/sun.gd")   # lane sun-l1: the night arc (env_sun)
const Weather = preload("res://sim/weather.gd")   # lane sun-l3: the env table (env_wx)
const WD = preload("res://sim/weather_defs.gd")

var now := 0                   # current tick (set at the top of Army.tick)
var los                        # sim/army/los.gd (terrain reads)
var walls_by := false          # los.walls has damage_by (the sim's colony walls); arena walls only damage (set_walls)
var spatial                    # sim/army/spatial.gd (units, 8-tile cells)
var squads                     # sim/army/squads.gd
var supply = null               # sim/army/supply.gd (wire-c H1; army.gd _init creates it): squads' food / ammo, turret rounds
var _sup_tu := false           # wire-c H4: some army turret row (F_FIXED) is tracked by supply (sticky; army.sup_sync on load)
const SUP_ROW := 1 << 30       # supply turret key of army row u = SUP_ROW + u (defences' tile keys stay below WORLD_W * WORLD_H)
var sim = null                 # the Sim (hero, difficulty, events); null in the arena harness
var difficulty := 1            # Defs.Difficulty
var env_sight_pct := 100       # night / storm cut sight ...
var env_ranged_hit := 0        # ... and ranged accuracy (bp)
# Lane sun-l1: with the real sun on (sim.sun_on) night depends on longitude, so the hot reads below take the unit's
# own column: sun_sight(x) / sun_hit(x). Derived every tick in army.tick from the sim clock: never saved or hashed.
var env_sun := false           # the real sun is on (false: env_sight_pct / env_ranged_hit everywhere, as before)
var _sun_n0 := 0               # first tile column in local night (the night is one arc of _sun_nlen columns, wrapping)
var _sun_nlen := 0
var _sun_sight_d := 100        # sight pct by local day / by local night (storm included)
var _sun_sight_n := 100
var _sun_hit_d := 0            # ranged hit cut (bp) by local day / by local night (storm included)
var _sun_hit_n := 0
# Lane sun-l3: with live weather on (sim.weather_on) the hot reads take the unit's weather cell too: one byte of the
# 80 x 40 env table (Weather.table) and two 64-entry tables (byte & 31 | local night << 5). env_sun is on as well.
var env_wx := false
var _wx_tab := PackedByteArray()
var _wx_lsight := PackedInt32Array()
var _wx_lhit := PackedInt32Array()
var _wx_lut_d := -1
var hero_frac := 0             # damage remainder on player 0's hero (1/1024 milli-hp)
var hero_frac_mp := PackedInt32Array()   # the same for pids 1.. (index pid - 1); saved / hashed only when non-zero
var fx := PackedInt32Array()   # view-only ring of recent hits: [tick, attacker, target, milli] x FX_RING
var fx_head := 0
var log_why: Array = []        # recent causes (dicts) for Army.why() and news; bounded, view/report only
var _qbuf := PackedInt32Array()
var _hb := PackedInt32Array()    # fine-chain bases (faction << fbits) of the factions a scan walks
const FX_RING := 256
const HALF_W := Defs.WORLD_W_SUB / 2
## The army spatial hash's fixed geometry: army.gd builds it as Spatial.new(SP_SHIFT, SP_BITS), and spatial.gd _init
## derives the rest the same way. The hot scans use these constants, not SP_SHIFT / .bits / ... (each of those is
## a dynamic property read on the untyped spatial; army.gd _init asserts they match).
const SP_SHIFT := 11
const SP_BITS := 8
const SP_MASK := (1 << SP_BITS) - 1
const SP_FSHIFT := SP_SHIFT - 1
const SP_FMASK := SP_MASK
const SP_FBITS := SP_BITS * 2
## Per squad: the latest tick a member took a blow from behind (flank_t[v] = now below), never saved; army.gd
## _rebuild_derived recomputes it from flank_t on load. It is >= every member's flank_t (members join as fresh rows,
## flank_t only rises at that write), so now - _sqft[sq] > FLANK_MEMORY means no member is flanked: _flanked and
## _flanked_n are 0 without walking the members. Indices past its size count as "never".
var _sqft := PackedInt32Array()

## Exact lookup copies of army_defs functions for the hot loops (built once when the script loads):
## CTR[a * CLS_COUNT + d] == AD.counter(a, d); HOS[a * FACTION_MAX + b] == 1 if AD.hostile(a, b).
static var CTR := _mk_ctr()
static var HOS0 := _mk_hos()
static var HOSM0 := _mk_hosm()      # HOSM0[a] bit b: b != a and AD.hostile(a, b) (the factions a target scan walks)
## relations.gd H3 (wire-b): this army's tables. The defaults share HOS0/HOSM0 (copy on write, no per-army copy);
## an MP world at war swaps in tables built from relations.hostile / may_target (army.gd set_hostility).
var HOS: PackedByteArray = HOS0
var HOSM: PackedInt32Array = HOSM0
## relations.gd H4 (wire-b): PVPF[a * FACTION_MAX + b] = 1 when a and b are two different players' factions (the
## blows that go through relations.pvp_hit at damage time). One byte read per blow; peace never calls relations.
static var PVPF := _mk_pvpf()
## away-fix 9: whom soldiers in the field must not hurt any more, the player's shield being up: squad -> that player's
## faction, and for shells (the gun can be gone when they land) shooter's faction * FACTION_MAX + that faction. Made
## anew by the Sim before every army tick from what is saved (sim._calm_sync); empty = nobody, one look a blow.
var calm := {}
var calm_shell := {}
static var CTR1K := _mk_ctr1k()     # CTR x 1024 (the target score's numerator)
static var POP8 := _mk_pop8()        # POP8[m] = set bits in m (0..255): melee slot masks
## AD.FORMS as ints: FORM_T[form * FT_N + FT_*] == int(AD.FORMS[form][field]).
const FT_FIELDS := ["all_round", "def_hit", "def_melee", "att_hit", "supp_pct", "speed_pct", "coh", "spacing"]
const FT_N := 8
const FT_ALLR := 0
const FT_DEFHIT := 1
const FT_DEFMEL := 2
const FT_ATTHIT := 3
const FT_SUPP := 4
const FT_SPEED := 5
const FT_COH := 6
const FT_SPACING := 7
static var FORM_T := _mk_form_t()

static func _mk_form_t() -> PackedInt32Array:
	var t := PackedInt32Array()
	t.resize(AD.FORMS.size() * FT_N)
	for f in AD.FORMS.size():
		for k in FT_N:
			t[f * FT_N + k] = int(AD.FORMS[f][FT_FIELDS[k]])
	return t

static func _mk_pop8() -> PackedByteArray:
	var t := PackedByteArray()
	t.resize(256)
	for m in 256:
		t[m] = _popcount(m)
	return t

static func _popcount(m: int) -> int:
	var c := 0
	while m != 0:
		m &= m - 1
		c += 1
	return c

static func _mk_ctr() -> PackedInt32Array:
	var t := PackedInt32Array()
	t.resize(AD.CLS_COUNT * AD.CLS_COUNT)
	for a in AD.CLS_COUNT:
		for d in AD.CLS_COUNT:
			t[a * AD.CLS_COUNT + d] = AD.counter(a, d)
	return t

static func _mk_hos() -> PackedByteArray:
	var t := PackedByteArray()
	t.resize(AD.FACTION_MAX * AD.FACTION_MAX)
	for a in AD.FACTION_MAX:
		for b in AD.FACTION_MAX:
			t[a * AD.FACTION_MAX + b] = 1 if AD.hostile(a, b) else 0
	return t

static func _mk_pvpf() -> PackedByteArray:
	var t := PackedByteArray()
	t.resize(AD.FACTION_MAX * AD.FACTION_MAX)
	for a in AD.FACTION_MAX:
		for b in AD.FACTION_MAX:
			var pa := AD.faction_pid(a)
			var pb := AD.faction_pid(b)
			t[a * AD.FACTION_MAX + b] = 1 if pa >= 0 and pb >= 0 and pa != pb else 0
	return t

## relations.gd H4/H6 (wire-b): a blow by player faction fa on player b_pid's unit, hero or wall, at DAMAGE time.
## Records the attempt (relations.pvp_hit; flips its hash gate past the war check). No relations bound = no PvP.
## v0.2.1 §6.4: aflags = the attacker's row flags; F_VEHICLE / F_INDIRECT blows land nothing ERA_GAP eras down.
func _pvp_lands(fa: int, b_pid: int, aflags: int = 0) -> bool:
	if sim == null or sim.relations == null:
		return false
	if (aflags & ERA_GATED) != 0 and not _era_ok(fa, b_pid, aflags):
		return false
	return sim.relations.pvp_hit(AD.faction_pid(fa), b_pid, now)

## defences.gd H5 / relations.gd H6 (wire-d): player fa's strike on player b_pid's structure (wall piece, turret, trap)
## goes through Defences.pvp_building_milli -> relations.building_damage at damage time: pvp_hit's war, protection and
## offline-shield gates plus the Chill floor (others_left = b_pid's buildings). Returns the milli to apply (0 = none).
func _pvp_struct_milli(fa: int, b_pid: int, milli: int, aflags: int = 0) -> int:
	if sim == null or sim.relations == null:
		return 0
	if (aflags & ERA_GATED) != 0 and not _era_ok(fa, b_pid, aflags):
		return 0
	var df = get(&"defences")
	if df == null:
		return milli if _pvp_lands(fa, b_pid, aflags) else 0
	var pl = sim.player(b_pid)
	var left: int = pl.colony.buildings.size() if pl != null and pl.colony != null else 0
	return int(df.building_milli(fa, b_pid, false, left, milli, now))

## ---- v0.2.1 modern combat (plan §6.4, §7.3): era gate, quality, shells, splash, indirect and area fire ----

## §6.4: vehicles and indirect fire do no PvP damage to a colony whose era is at least ERA_GAP below the attacker's.
const ERA_GAP := 2
const ERA_GATED := AD.F_VEHICLE | AD.F_INDIRECT | AD.F_SHORE_FIRE | AD.F_ASM_BOMB   # navy-n4: + the shore / bomb rows

## ---- navy-n4 (navy-air plan): SHIP / PLANE combat rules. The counter rows (AD.COUNTER SHIP 12, PLANE 13) need no
## code: strike, splash and morale read CTR by class. Two engage rules, checked where a blow or shell is taken:
##   air rule:   an F_AIRBORNE target is hit only by an F_AA row (fighter, destroyer); splash skips planes unless
##               the shell's row is F_AA (defences.gd: only the AA gun aims at a PLANE).
##   shore rule: an F_NAVAL row hits a land target (unit or wall piece; not a ship or plane) only within SHORE_RANGE.
## Shore bombard: an F_SHORE_FIRE shell aimed at a land target is area fire (SH_FL bit 1), so it also hits a wall
## piece on its tile through _impact_wall: the PvP structure rules (war, protection days, offline shield, Chill floor)
## and the era gate (F_VEHICLE) apply as for any vehicle. Colony buildings are never hit: no new griefing path.
## Coordinator hooks (army.gd, not here): _pick / indirect_pick callers use engage_ok(u, v, d2) so a ship or a rifle
## does not pick what it cannot hit; _act may call fire_area_act for AREA_FIRE_FLAGS rows (ships shell a tile).
const SHORE_RANGE := 160 * AD.SUB / 10                 # 16 tiles (SUB)
const SHORE_R2 := SHORE_RANGE * SHORE_RANGE
const NAVY_FLAGS := AD.F_NAVAL | AD.F_AIRBORNE         # one mask test keeps every land-only blow on its old path
const AREA_FIRE_FLAGS := AD.F_INDIRECT | AD.F_SHORE_FIRE
const SHELL_FLAGS := AD.F_SPLASH | AD.F_INDIRECT       # a shell gun (strike fires a shell for a ranged row)

## Air rule by row flags: may a row with flags af hit a target with flags vf at all (range aside)?
static func can_aim(af: int, vf: int) -> bool:
	return (vf & AD.F_AIRBORNE) == 0 or (af & AD.F_AA) != 0

## Both rules: may u hit v at squared distance d2 (SUB^2)? True for every pair with no ship or plane in it.
func engage_ok(u: int, v: int, d2: int) -> bool:
	var fu := flags[u]
	var fv := flags[v]
	if ((fu | fv) & NAVY_FLAGS) == 0:
		return true
	if (fv & AD.F_AIRBORNE) != 0 and (fu & AD.F_AA) == 0:
		return false
	if (fu & AD.F_AIRBORNE) != 0 and (fv & AD.F_FIXED) != 0:
		return false     # navy-n10 (Owen: "Troops + vehicles only"): a plane never hits a tower, turret or gun
	return (fu & AD.F_NAVAL) == 0 or (fv & NAVY_FLAGS) != 0 or d2 <= SHORE_R2
var _era_t := -1                        # tick of the _era_c cache (derived, never saved)
var _era_c := PackedInt32Array()        # colony era per pid this tick (-1 = not read yet)

## Quality: the `qual` row field (units.gd, L7), grade 0 = no change.

## Shell ring (§7.3): a fired F_SPLASH / F_INDIRECT shot is a pending impact, saved and hashed. Fixed capacity
## SHELLS_MAX rows of SH_N ints, kept in push (seq) order; allocated on the first shot, so an army that never
## fires one has no pool, no save key and no hash change.
const SHELLS_MAX := 512
const SH_N := 11
const SH_LAND := 0      # tick it lands
const SH_X := 1         # impact point (SUB)
const SH_Y := 2
const SH_KIND := 3      # shooter's kind (splash radius, class, pen, suppression, struct)
const SH_FAC := 4       # shooter's faction
const SH_SEQ := 5       # push order (ties of SH_LAND resolve in it)
const SH_U := 6         # shooter row (xp credit only while that row is still the same kind and faction); SH_ABOVE: -2 - the player it is meant for, -1 = nobody
const SH_HIT := 7       # hit chance (bp) at firing
const SH_DM := 8        # damage (milli-hp) at firing, quality included
const SH_MULT := 9      # situational multiplier (per mille) at firing
const SH_FL := 10       # bit 1 = area fire (FIRE_AREA order: also hits a wall piece on the tile), SH_ABOVE
const SH_ABOVE := 2     # orbit O4: SH_FL bit 2 = from a ship overhead (shell_from_above): soldiers and vehicles only
var shells := PackedInt32Array()
var shells_n := 0
var _shell_seq := 0
var _shell_min := 0                     # earliest SH_LAND of the pool (derived)
var _shb := PackedInt32Array()          # due rows of one step (reused)
var _spb := PackedInt32Array()          # splash targets of one impact, ascending id (reused)
var _ipb := PackedInt32Array()          # indirect_pick candidates (reused)
## FIRE_AREA: per squad [tx, ty] (tile; -1 = none). Saved / hashed only when non-empty (trailing empties trimmed).
var _fa := PackedInt32Array()
static var _FA_OP: int = int(AD.Op.get("FIRE_AREA", -1))

## Per kind copies of the row fields an impact reads (the shooter row may be gone when its shell lands).
static var K_CLS := _mk_k("cls", 1)
static var K_PEN := _mk_k("pen", 1)
static var K_STRC := _mk_k("struct", 1)
static var K_SPS := _mk_k("supp", 1)
static var K_FL := _mk_k("flags", 1)
static var K_SPLR := _mk_k("splash", 0)  # splash radius (SUB), SUB / 2 .. SPLASH_R_MAX
static var K_ABOVE: int = AD.kind_index("artillery")   # a ship's shell bursts like a howitzer's (2 tiles, pen 150)

static func _mk_k(f: String, mode: int) -> PackedInt32Array:
	var t := PackedInt32Array()
	t.resize(AD.UNITS.size())
	for k in AD.UNITS.size():
		var v := int(AD.UNITS[k].get(f, 0))
		if mode == 0:
			v = clampi(v * AD.SUB / 10, AD.SUB / 2, AD.SPLASH_R_MAX)
		t[k] = v
	return t

## Colony era of player pid this tick (sim/tech.gd era_of; cached per tick, derived).
func _era_pid(pid: int) -> int:
	if pid < 0 or sim == null:
		return 0
	if _era_t != now:
		_era_t = now
		_era_c.fill(-1)
	if pid >= _era_c.size():
		var k := _era_c.size()
		_era_c.resize(pid + 1)
		for i in range(k, pid + 1):
			_era_c[i] = -1
	if _era_c[pid] < 0:
		var pl = sim.player(pid)     # Tech.era_of(colony), inline (no preload of sim/tech.gd from the army)
		var t = pl.colony.get("tech") if pl != null and pl.colony != null else null
		_era_c[pid] = 0 if t == null else int(t.era())
	return _era_c[pid]

## §6.4: may a blow with row flags aflags by player faction fa hurt player b_pid at all? Foot always may.
func _era_ok(fa: int, b_pid: int, aflags: int) -> bool:
	if (aflags & ERA_GATED) == 0 or sim == null:
		return true
	return _era_pid(b_pid) > _era_pid(AD.faction_pid(fa)) - ERA_GAP

## Quality grade of row u (0 when the field is missing).
func _qual_of(u: int) -> int:
	return clampi(qual[u], 0, AD.QUAL_HIT.size() - 1)

## Hit chance (bp) with quality grade q: + QUAL_HIT, capped at HIT_MAX.
static func qual_hit(hit: int, q: int) -> int:
	return mini(hit + AD.qual_bp(AD.QUAL_HIT, q), AD.HIT_MAX)

## Damage (milli) with quality grade q: x (10000 + QUAL_DMG) / 10000.
static func qual_dmg(dm: int, q: int) -> int:
	return dm * (10000 + AD.qual_bp(AD.QUAL_DMG, q)) / 10000

## Flight time (ticks) over d2 (SUB^2): 2 ticks per tile + 6.
static func flight_ticks(d2: int) -> int:
	return (AD.isqrt(d2) >> 8) * 2 + 6

## Push a shell landing at (px, py) on tick land. Ring full: the oldest lands at once first.
func shell_push(u: int, px: int, py: int, land: int, hit: int, dm: int, mult: int, fl: int) -> void:
	_shell_row(kind[u], faction[u], u, px, py, land, hit, dm, mult, fl)

## Orbit O4: a shell from a ship overhead, of the player whose army faction is `fac`, at (px, py) in SUB, landing on
## tick `land` (THIS planet Sim's tick; now or later) for dm milli-hp. It bursts like a howitzer's shell: soldiers and
## vehicles of his enemies within 2 tiles, half beyond 1; one hit still takes HIT_CAP_PCT of a soldier's health at
## most. Never a wall, gun or turret (houses take no shells at all). War, first-days shield and the era rule are asked
## per target when it LANDS, and so is who is in the game: a shell of a player who left, or on one, does nothing.
## `foe` = the player it is meant for: of all players only he is hurt (raiders and animals as ever). -1 = no such limit.
func shell_from_above(fac: int, px: int, py: int, land: int, dm: int, foe: int = -1) -> void:
	if live == 0:
		return               # nobody to hit, and an army with no rows never steps its shells
	_shell_row(K_ABOVE, fac, -2 - foe if foe >= 0 else -1, px, py, land, AD.HIT_MAX, dm, 1000, SH_ABOVE)

## False only for a player the Sim says is out of the game (sim.gd online: here or on another planet or ship).
func _in_game(pid: int) -> bool:
	return sim == null or not sim.has_method("online") or bool(sim.online(pid))

func _shell_row(k: int, fac: int, u: int, px: int, py: int, land: int, hit: int, dm: int, mult: int, fl: int) -> void:
	if shells_n >= SHELLS_MAX:
		_impact(0)
		shells_n -= 1
		for i in shells_n * SH_N:
			shells[i] = shells[i + SH_N]
		_shell_min_calc()
	if shells.size() < SHELLS_MAX * SH_N:
		shells.resize(SHELLS_MAX * SH_N)
	var b := shells_n * SH_N
	shells[b + SH_LAND] = land
	shells[b + SH_X] = posmod(px, Defs.WORLD_W_SUB)
	shells[b + SH_Y] = py
	shells[b + SH_KIND] = k
	shells[b + SH_FAC] = fac
	shells[b + SH_SEQ] = _shell_seq
	shells[b + SH_U] = u
	shells[b + SH_HIT] = hit
	shells[b + SH_DM] = dm
	shells[b + SH_MULT] = mult
	shells[b + SH_FL] = fl
	_shell_seq += 1
	_shell_min = land if shells_n == 0 else mini(_shell_min, land)
	shells_n += 1

func _shell_min_calc() -> void:
	var m := 0
	for i in shells_n:
		var l := shells[i * SH_N + SH_LAND]
		if i == 0 or l < m:
			m = l
	_shell_min = m
	if shells_n == 0:
		_shell_seq = 0

## Land every due shell, in (land tick, seq) order. Coordinator hook: army.gd tick calls
## `if shells_n > 0: shells_step()` at the start of the combat step (after `now` is set).
func shells_step() -> void:
	if shells_n == 0 or now < _shell_min:
		return
	var nd := 0
	for i in shells_n:
		var li := shells[i * SH_N + SH_LAND]
		if li > now:
			continue
		if nd >= _shb.size():
			_shb.resize(maxi(16, _shb.size() * 2))
		var j := nd
		while j > 0 and shells[_shb[j - 1] * SH_N + SH_LAND] > li:   # rows sit in seq order: stable
			_shb[j] = _shb[j - 1]
			j -= 1
		_shb[j] = i
		nd += 1
	for k in nd:
		_impact(_shb[k])
	var w := 0
	for i in shells_n:
		var b := i * SH_N
		if shells[b + SH_LAND] <= now:
			continue
		if w != i:
			var o := w * SH_N
			for f in SH_N:
				shells[o + f] = shells[b + f]
		w += 1
	shells_n = w
	_shell_min_calc()

## One impact: up to SPLASH_MAX hostile rows within the kind's splash radius, ascending id; full damage inside half
## the radius, half outside; PvP per target at damage time (era gate included); never friendly.
func _impact(i: int) -> void:
	var b := i * SH_N
	var px := shells[b + SH_X]
	var py := shells[b + SH_Y]
	var k := shells[b + SH_KIND]
	var fa := shells[b + SH_FAC]
	var su := shells[b + SH_U]
	var above := (shells[b + SH_FL] & SH_ABOVE) != 0
	if above and AD.faction_pid(fa) >= 0 and not _in_game(AD.faction_pid(fa)):
		return               # its player left while it flew
	var only := -2 - su if above and su < -1 else -1     # the one player it is meant for
	var by := -1
	if su >= 0 and su < n and state[su] != AD.St.FREE and state[su] != AD.St.DOWNED and kind[su] == k and faction[su] == fa:
		by = su
	var r := K_SPLR[k]
	var r2 := r * r
	var h2 := r2 / 4
	# navy-n10: a bomb never hurts an emplacement; neither does a shell from above
	var skf := AD.F_FIXED if above or K_CLS[k] == AD.Cls.PLANE else 0
	# the SPLASH_MAX lowest ids within r, kept sorted
	var cnt := 0
	if _spb.size() < AD.SPLASH_MAX:
		_spb.resize(AD.SPLASH_MAX)
	var head: PackedInt32Array = spatial.fhead
	var nxt: PackedInt32Array = spatial.fnxt
	var cx := px >> SP_FSHIFT
	var cy := py >> SP_FSHIFT
	var rr := (r + (1 << SP_FSHIFT) - 1) >> SP_FSHIFT
	var hm: int = spatial.fpres & HOSM[fa]     # only hostile factions with linked rows (their fine chains exist)
	var g := -1
	while hm != 0:
		g += 1
		var on := (hm & 1) != 0
		hm >>= 1
		if not on or (only >= 0 and AD.is_player(g) and AD.faction_pid(g) != only):
			continue
		var fb := g << SP_FBITS
		for oy in range(-rr, rr + 1):
			var row := fb | (((cy + oy) & SP_FMASK) << SP_BITS)
			for ox in range(-rr, rr + 1):
				var w := head[row | ((cx + ox) & SP_FMASK)]
				while w >= 0:
					if state[w] != AD.St.DOWNED and state[w] != AD.St.FREE and (flags[w] & skf) == 0 and (cnt < AD.SPLASH_MAX or w < _spb[cnt - 1]):
						var dx := x[w] - px
						if dx > HALF_W or dx <= -HALF_W:
							dx = Defs.wrap_delta_sub(x[w], px)
						var dy := y[w] - py
						if dx * dx + dy * dy <= r2:
							var j := mini(cnt, AD.SPLASH_MAX - 1)
							while j > 0 and _spb[j - 1] > w:
								_spb[j] = _spb[j - 1]
								j -= 1
							_spb[j] = w
							if cnt < AD.SPLASH_MAX:
								cnt += 1
					w = nxt[w]
	var hit := shells[b + SH_HIT]
	var dm := shells[b + SH_DM]
	var mult := shells[b + SH_MULT]
	var kc := K_CLS[k] * AD.CLS_COUNT
	var kp := K_PEN[k]
	var ks := K_SPS[k]
	var kf := K_FL[k]
	for z in cnt:
		var w := _spb[z]
		if state[w] == AD.St.DOWNED or state[w] == AD.St.FREE:
			continue
		if (flags[w] & AD.F_AIRBORNE) != 0 and (kf & AD.F_AA) == 0:
			continue     # navy-n4 air rule: a ground burst never reaches a plane
		if above and AD.faction_pid(faction[w]) >= 0 and not _in_game(AD.faction_pid(faction[w])):
			continue
		if PVPF[fa * AD.FACTION_MAX + faction[w]] != 0 and not _pvp_lands(fa, AD.faction_pid(faction[w]), kf):
			continue
		if not calm_shell.is_empty() and calm_shell.has(fa * AD.FACTION_MAX + faction[w]):
			continue
		var dx := Defs.wrap_delta_sub(x[w], px)
		var dy := y[w] - py
		var q := damage_q(dm if dx * dx + dy * dy <= h2 else dm / 2, hit, CTR[kc + cls[w]], arm[w] - kp, mult, hpmax[w])
		var tot := q + hpf[w]
		var lost := tot >> AD.FRAC_BITS
		hpf[w] = tot & ((1 << AD.FRAC_BITS) - 1)
		hp[w] -= lost
		if ks > 0:
			var sw := squad[w]
			var add := ks * (100 if sw < 0 else FORM_T[squads.form[sw] * FT_N + FT_SUPP]) / 100
			if add > 0:
				supp[w] = mini(AD.SUPP_MAX, supp[w] + add)
		aware[w] = now + AD.AWARE_TICKS
		if target[w] == -1:
			wait_t[w] = -1
		_fx(by if by >= 0 else w, w, lost)
		if hp[w] <= 0:
			if by >= 0:
				xp[by] += 10
			_down(w, by)
	if (shells[b + SH_FL] & 1) != 0 and los != null and los.walls != null and K_CLS[k] != AD.Cls.PLANE:
		_impact_wall(fa, k, px / AD.SUB, py / AD.SUB, dm)

## Area fire on a wall piece at tile (tx, ty): strike_wall's maths with the shooter kind's struct multiplier.
func _impact_wall(fa: int, k: int, tx: int, ty: int, dm: int) -> void:
	var w = los.walls
	var hm := int(w.hpmax_at(tx, ty))
	if hm <= 0:
		return
	if w.has_method("owner_at"):
		var ow := int(w.owner_at(tx, ty))
		if ow == fa or (ow >= 0 and HOS[fa * AD.FACTION_MAX + ow] == 0):
			return     # never friendly
	if walls_by and not calm_shell.is_empty() and int(w.pid_at(tx, ty)) >= 0 \
			and calm_shell.has(fa * AD.FACTION_MAX + AD.player_faction(int(w.pid_at(tx, ty)))):
		return
	var q := damage_q(dm * K_STRC[k] / 1000, AD.HIT_MAX, 100, int(w.armour_at(tx, ty)) - K_PEN[k], 1000, hm)
	var milli := q >> AD.FRAC_BITS
	var op := int(w.pid_at(tx, ty)) if walls_by and AD.is_player(fa) else -1
	if op >= 0 and PVPF[fa * AD.FACTION_MAX + AD.player_faction(op)] != 0:
		milli = _pvp_struct_milli(fa, op, milli, K_FL[k])
	if not walls_by:
		w.damage(tx, ty, milli)
	elif milli > 0 and w.damage_by(tx, ty, milli, fa):
		var df = get(&"defences")
		if df != null:
			df.remove_turret(tx, ty)

## u (F_SPLASH or F_INDIRECT, ranged) fires a shell at v's spot: the terms are taken now, the damage lands later.
func _fire_shell(u: int, v: int, d2: int) -> void:
	var terms := strike_terms(u, v, d2, false)
	var hit := terms[0]
	var mult := terms[1]
	var dm := dmg[u] * AD.MILLI
	var qg := qual[u]     # v0.2.1 quality grade (0 = no change)
	if qg != 0:
		hit = qual_hit(hit, qg)
		dm = qual_dmg(dm, qg)
	var sfl := 1 if (flags[u] & AD.F_SHORE_FIRE) != 0 and (flags[v] & NAVY_FLAGS) == 0 else 0   # navy-n4 shore bombard
	shell_push(u, x[v], y[v], now + flight_ticks(d2), hit, dm, mult, sfl)
	ready[u] = maxi(ready[u], now) + cdmax[u]
	fired[u] = now
	run[u] = 0
	face[u] = Los.dir8(Defs.wrap_delta_sub(x[v], x[u]), y[v] - y[u])
	if ammomax[u] > 0:
		ammo[u] -= 1

## FIRE_AREA order: squad sq's indirect guns shell tile (tx, ty) until the order changes; tx < 0 clears.
## Coordinator hook: AD.Op gains FIRE_AREA (+ OP_NAMES "fire_area") and apply_command / orders route to this.
func fire_area(sq: int, tx: int, ty: int) -> void:
	if sq < 0:
		return
	if tx < 0:
		if sq * 2 < _fa.size():
			_fa[sq * 2] = -1
			_fa[sq * 2 + 1] = -1
			var m := _fa.size()
			while m >= 2 and _fa[m - 2] < 0:
				m -= 2
			_fa.resize(m)
		return
	var k := _fa.size()
	if k < (sq + 1) * 2:
		_fa.resize((sq + 1) * 2)
		for i in range(k, (sq + 1) * 2):
			_fa[i] = -1
	_fa[sq * 2] = posmod(tx, Defs.WORLD_W)
	_fa[sq * 2 + 1] = ty

## Squad sq's area-fire tile x (-1 none).
func fire_area_tx(sq: int) -> int:
	return _fa[sq * 2] if sq >= 0 and sq * 2 < _fa.size() else -1

## An F_INDIRECT row under a FIRE_AREA order shells the tile when in range and loaded. True = handled (fired or
## reloading); false = not applicable or out of range / dry (the caller moves or fights as usual).
## Coordinator hook: army.gd _act calls it first for F_INDIRECT rows.
func fire_area_act(u: int) -> bool:
	if (flags[u] & AREA_FIRE_FLAGS) == 0:
		return false
	var sq := squad[u]
	if sq < 0 or sq * 2 >= _fa.size() or _fa[sq * 2] < 0:
		return false
	if _FA_OP >= 0 and squads.op[sq] != _FA_OP:
		fire_area(sq, -1, 0)     # the order changed: drop the tile
		return false
	if ammomax[u] > 0 and ammo[u] <= 0:
		return false
	var px := _fa[sq * 2] * AD.SUB + AD.SUB / 2
	var py := _fa[sq * 2 + 1] * AD.SUB + AD.SUB / 2
	var dx := Defs.wrap_delta_sub(px, x[u])
	var dy := py - y[u]
	var d2 := dx * dx + dy * dy
	if d2 > rng[u] * rng[u] or ((flags[u] & AD.F_INDIRECT) == 0 and d2 > SHORE_R2):   # navy-n4: a ship shells the shore
		return false
	if ready[u] > now:
		return true
	var hit := clampi(hitb[u] + rank[u] * AD.RANK_HIT - (env_ranged_hit if not env_sun else (sun_hit(x[u]) if not env_wx else wx_hit(x[u], y[u]))), AD.HIT_MIN, AD.HIT_MAX)
	var dm := dmg[u] * AD.MILLI
	var qg := qual[u]     # v0.2.1 quality grade (0 = no change)
	if qg != 0:
		hit = qual_hit(hit, qg)
		dm = qual_dmg(dm, qg)
	shell_push(u, px, py, now + flight_ticks(d2), hit, dm, 1000, 1)
	ready[u] = maxi(ready[u], now) + cdmax[u]
	fired[u] = now
	run[u] = 0
	face[u] = Los.dir8(dx, dy)
	if ammomax[u] > 0:
		ammo[u] -= 1
	return true

## Indirect target for F_INDIRECT row u: a hostile within its range that its side knows of (within u's sight, or
## striking a friendly row, or the target of a squad mate), no line of sight needed. Highest threat, then nearest,
## then lowest id; -1 none. Stateless. Coordinator hook: army.gd _think uses it for F_INDIRECT rows (re-target every
## 15 ticks) and skips the LOS chase for them.
## Lane sun-l1 (env_sun): sight pct at army x (SUB units, wrapped) from its column's local day or night.
func sun_sight(xs: int) -> int:
	return _sun_sight_n if posmod((xs >> 8) - _sun_n0, Defs.WORLD_W) < _sun_nlen else _sun_sight_d

## Lane sun-l1 (env_sun): ranged hit cut (bp) at army x.
func sun_hit(xs: int) -> int:
	return _sun_hit_n if posmod((xs >> 8) - _sun_n0, Defs.WORLD_W) < _sun_nlen else _sun_hit_d

## Lane sun-l3 (env_wx): sight pct at army (x, y) (SUB units) from its weather cell and its local night.
func wx_sight(xs: int, ys: int) -> int:
	return _wx_lsight[(_wx_tab[(ys >> 16) * WD.TAB_W + (xs >> 16)] & 31) | (32 if posmod((xs >> 8) - _sun_n0, Defs.WORLD_W) < _sun_nlen else 0)]

## Lane sun-l3 (env_wx): ranged hit cut (bp) at army (x, y).
func wx_hit(xs: int, ys: int) -> int:
	return _wx_lhit[(_wx_tab[(ys >> 16) * WD.TAB_W + (xs >> 16)] & 31) | (32 if posmod((xs >> 8) - _sun_n0, Defs.WORLD_W) < _sun_nlen else 0)]

## Lane sun-l3: per army tick with the weather on (army.tick, after the sun block): the table, the night arc (sun
## off: the shared clock's night, all columns or none) and the two lookup tables (rebuilt when the difficulty changes).
func wx_env(s, night: bool) -> void:
	if not s.sun_on:
		_sun_n0 = 0
		_sun_nlen = Defs.WORLD_W if night else 0
	_wx_tab = Weather.table(s)
	if _wx_tab.size() != WD.TAB_W * WD.TAB_H:   # not stamped yet: clear everywhere
		_wx_tab = PackedByteArray()
		_wx_tab.resize(WD.TAB_W * WD.TAB_H)
	if _wx_lut_d != difficulty:
		_wx_lut_d = difficulty
		_wx_lsight.resize(64)
		_wx_lhit.resize(64)
		for i in 64:
			var n := i >= 32
			_wx_lsight[i] = (AD.NIGHT_SIGHT_PCT if n else 100) * Weather.sight_pct_b(i & 31, difficulty) / 100
			_wx_lhit[i] = (AD.NIGHT_HIT if n else 0) + Weather.hit_bp_b(i & 31, difficulty)

## Lane sun-l1: the columns in local night at planet time day_time, as one wrapping arc (Sun.night_arc: the same test
## sim.is_night_at makes, column by column).
func sun_arc(day_time: int) -> void:
	var arc := Sun.night_arc(day_time)
	_sun_n0 = arc.x
	_sun_nlen = arc.y

func indirect_pick(u: int) -> int:
	var fu := faction[u]
	var r := rng[u]
	var r2 := r * r
	var sg := sight[u] * (env_sight_pct if not env_sun else (sun_sight(x[u]) if not env_wx else wx_sight(x[u], y[u]))) / 100
	var sg2 := sg * sg
	var su := squad[u]
	var rc := (r >> SP_SHIFT) + 1
	var cnt: int = spatial.query(x[u], y[u], rc, _ipb)
	var best := -1
	var bt := -1
	var bd := 0
	for c in cnt:
		var v := _ipb[c]
		if state[v] == AD.St.DOWNED or state[v] == AD.St.FREE or HOS[fu * AD.FACTION_MAX + faction[v]] == 0 \
				or (flags[v] & AD.F_AIRBORNE) != 0:
			continue     # navy-n4 air rule: indirect fire never aims at a plane
		var dx := Defs.wrap_delta_sub(x[v], x[u])
		var dy := y[v] - y[u]
		var d2 := dx * dx + dy * dy
		if d2 > r2:
			continue
		var known := d2 <= sg2
		if not known:
			var tv := target[v]
			known = tv >= 0 and tv < n and state[tv] != AD.St.FREE and faction[tv] == fu
		if not known and su >= 0:
			for m in squads.members[su]:
				if target[m] == v:
					known = true
					break
		if not known:
			continue
		var th := threat[v]
		if th > bt or (th == bt and (d2 < bd or (d2 == bd and v < best))):
			best = v
			bt = th
			bd = d2
	return best

## COLD resolver (army.gd side_dps hook): splash rows count as dps x (1 + min(targets, 4)) / 2, targets estimated
## from the splash radius (3 per square tile of radius, 1..SPLASH_MAX). Others unchanged.
static func cold_splash_dps(dps: int, k: int) -> int:
	if k < 0 or k >= K_FL.size() or (K_FL[k] & AD.F_SPLASH) == 0:
		return dps
	var rt := int(AD.UNITS[k].get("splash", 0))   # tenths of a tile
	var t := clampi(3 * rt * rt / 100, 1, AD.SPLASH_MAX)
	return dps * (1 + mini(t, 4)) / 2

## Save / hash: the shells and area-fire tiles ride with the rows; nothing is added while both are empty.
func rows_to_dict() -> Dictionary:
	var d := super()
	if shells_n > 0:
		d["shells"] = {"w": SH_N, "seq": _shell_seq, "d": Array(shells.slice(0, shells_n * SH_N))}
	if not _fa.is_empty():
		d["fire_area"] = Array(_fa)
	return d

func rows_from_dict(d: Dictionary) -> void:
	super(d)
	shells_n = 0
	_shell_seq = 0
	_shell_min = 0
	_era_t = -1
	_fa = PackedInt32Array()
	var sd = d.get("shells")
	if sd is Dictionary and int(sd.get("w", SH_N)) == SH_N:
		var arr: Array = sd.get("d", [])
		var rows := mini(arr.size() / SH_N, SHELLS_MAX)
		if rows > 0:
			if shells.size() < SHELLS_MAX * SH_N:
				shells.resize(SHELLS_MAX * SH_N)
			for i in rows * SH_N:
				shells[i] = int(arr[i])
			shells_n = rows
			_shell_min_calc()
			_shell_seq = int(sd.get("seq", rows))
	var fl = d.get("fire_area")
	if fl is Array:
		for e in fl:
			_fa.append(int(e))

func rows_canonical() -> PackedInt32Array:
	var out := super()
	if shells_n > 0:
		out.append(-4002)     # (units.gd's vehicle-field tail is -4000)
		out.append(_shell_seq)
		out.append(shells_n)
		out.append_array(shells.slice(0, shells_n * SH_N))
	if not _fa.is_empty():
		out.append(-4001)
		out.append(_fa.size())
		out.append_array(_fa)
	return out

static func _mk_hosm() -> PackedInt32Array:
	var t := PackedInt32Array()
	t.resize(AD.FACTION_MAX)
	for a in AD.FACTION_MAX:
		for b in AD.FACTION_MAX:
			if b != a and AD.hostile(a, b):
				t[a] |= 1 << b
	return t

static func _mk_ctr1k() -> PackedInt32Array:
	var t := _mk_ctr()
	for i in t.size():
		t[i] *= 1024
	return t

## The damage of one attack in 1/1024 milli-hp. Pure; the order of operations is part of the spec:
##   m = counter% x 10  -> x 100 / (100 + armour_eff)  -> x mult / 1000  -> at least MULT_FLOOR
##   q = dmg_milli x 1024 x hit / 10000 x m / 1000, capped at HIT_CAP_PCT of the target's max hp.
static func damage_q(dmg_milli: int, hit_bp: int, counter_pct: int, armour_eff: int, mult: int, target_hpmax: int) -> int:
	var m := counter_pct * 10
	m = m * 100 / (100 + maxi(0, armour_eff))
	m = m * mult / 1000
	if m < AD.MULT_FLOOR:
		m = AD.MULT_FLOOR
	var q := (dmg_milli << AD.FRAC_BITS) * hit_bp / 10000
	q = q * m / 1000
	var cap := (target_hpmax * AD.HIT_CAP_PCT / 100) << AD.FRAC_BITS
	return mini(q, cap)

## Effective reach of u (SUB) against a target at elevation ev: range + high-ground bonus, cut by night/weather
## for ranged units (never under melee reach).
func reach_of(u: int, ev: int) -> int:
	var r := rng[u]
	if (flags[u] & AD.F_RANGED) != 0:
		var de := elev[u] - ev
		if de > 0:
			r += de * AD.ELEV_RANGE
		r = r * (env_sight_pct if not env_sun else (sun_sight(x[u]) if not env_wx else wx_sight(x[u], y[u]))) / 100
		var mr := AD.MELEE_FALLBACK_RNG * AD.SUB / 10
		if r < mr:
			r = mr
	return r

## Hit chance (bp) and situational multiplier (per mille) of u striking v right now. Returns [hit, mult, flags]
## where flags bit 1 = rear, 2 = ambush, 4 = charge. `fallback` = a ranged unit striking in melee.
func strike_terms(u: int, v: int, d2: int, fallback: bool) -> PackedInt32Array:
	var ranged := (flags[u] & AD.F_RANGED) != 0 and not fallback
	var cu := cls[u]
	var cv := cls[v]
	var hit := hitb[u] + rank[u] * AD.RANK_HIT
	var mult := 1000
	var fl := 0
	var dux := Defs.wrap_delta_sub(x[u], x[v])
	var duy := y[u] - y[v]
	var rel := (Los.dir8(dux, duy) - face[v]) & 7
	var rear := rel >= 3 and rel <= 5
	var front := rel <= 1 or rel == 7
	var sv0 := squad[v]
	if (flags[v] & AD.F_FIXED) != 0 or (sv0 >= 0 and FORM_T[squads.form[sv0] * FT_N + FT_ALLR] != 0):
		rear = false     # closed ranks (tight) and emplacements (they turn): no rear arc, every side is a front
		front = true
	var de := elev[u] - elev[v]
	if ranged:
		var dist_t := AD.isqrt(d2) >> 8
		var half := (rng[u] >> 8) / 2
		if dist_t > half:
			hit -= (dist_t - half) * AD.FALLOFF_HIT
		hit -= los.cover(x[u], y[u], x[v], y[v], elev[u] > elev[v])
		if mvt[v] > 0:
			hit -= AD.MOVING_HIT
		hit += de * AD.ELEV_HIT
		hit -= env_ranged_hit if not env_sun else (sun_hit(x[u]) if not env_wx else wx_hit(x[u], y[u]))
		var sv := squad[v]
		if sv >= 0:
			hit += FORM_T[squads.form[sv] * FT_N + FT_DEFHIT]
	else:
		var sm := squad[v]
		if sm >= 0:
			hit += FORM_T[squads.form[sm] * FT_N + FT_DEFMEL]
		if de < 0:
			for i in -de:
				mult = mult * AD.ELEV_MELEE_PCT / 100
		elif de > 0:
			hit += de * (AD.ELEV_HIT / 2)
	if supp[u] >= AD.SUPP_SUPPRESSED:
		hit -= AD.SUPP_HIT
	if rear:
		hit += AD.REAR_HIT
		mult = mult * AD.REAR_PCT / 100
		fl |= 1
	hit -= fat[u] * AD.FATIGUE_HIT / AD.FATIGUE_MAX
	hit -= int(AD.WOUND_HIT[wound(u)])
	var su := squad[u]
	if su >= 0:
		hit += FORM_T[squads.form[su] * FT_N + FT_ATTHIT]
	# Spears standing against cavalry in their front arc: a braced pike wall (no charge, spear hits better).
	if cu == AD.Cls.CAVALRY and cv == AD.Cls.SPEAR and front and mvt[v] == 0:
		hit -= AD.BRACE_HIT
	elif (flags[u] & AD.F_CHARGE) != 0 and not ranged and run[u] >= AD.CHARGE_RUN:
		mult = mult * AD.CHARGE_PCT / 100
		fl |= 4
	if cu == AD.Cls.SPEAR and cv == AD.Cls.CAVALRY and mvt[u] == 0:
		hit += AD.BRACE_HIT
	# ambush: the attacker is unseen. It strikes from concealment it has not yet given away (each hidden shooter's
	# first shot of a volley is unseen, even after the first one alerted the squad), or the target has spotted no
	# enemy yet and the attacker is hidden or beyond its sight. A foe in the open within sight is never a surprise,
	# however late the target's last look round was (scan phases must not decide fights).
	var hidden := conc[u] != 0 and now - fired[u] > AD.REVEAL_TICKS
	var sv2 := sight[v] * (env_sight_pct if not env_sun else (sun_sight(x[v]) if not env_wx else wx_sight(x[v], y[v]))) / 100
	if (aware[v] < now and (hidden or d2 > sv2 * sv2)) or (ranged and hidden and d2 > AD.CONCEAL_DETECT * AD.CONCEAL_DETECT):
		hit += AD.AMBUSH_HIT
		mult = mult * AD.AMBUSH_PCT / 100
		fl |= 2
	hit = clampi(hit, AD.HIT_MIN, AD.HIT_MAX)
	var out := _qbuf
	if out.size() < 3:
		out.resize(3)
	out[0] = hit
	out[1] = mult
	out[2] = fl
	return out

## u hits v (both live, in reach). Applies damage, cooldown, ammo, suppression, awareness, shocks, downs.
## navy-af: a shell gun (SHELL_FLAGS) never fires its shell at a plane: an F_AA one's blow at a plane is its AA, a
## direct blow (the row's own numbers, cooldown and rounds). Picked by _pick under an order, or by air.gd _aa.
## u is on its way home from a player whose shield is up and f is that player's faction: the blow lands nothing.
func _calm_blow(u: int, f: int) -> bool:
	if int(calm.get(squad[u], -1)) != f:
		return false
	ready[u] = maxi(ready[u], now) + cdmax[u]
	fired[u] = now
	return true

func strike(u: int, v: int, d2: int, fallback: bool) -> void:
	if not calm.is_empty() and squad[u] >= 0 and _calm_blow(u, faction[v]):
		return
	if ((flags[u] | flags[v]) & NAVY_FLAGS) != 0 and not engage_ok(u, v, d2):
		ready[u] = maxi(ready[u], now) + (AD.MELEE_FALLBACK_CD if fallback else cdmax[u])   # navy-n4: air / shore
		fired[u] = now                                                                      # rule, the blow lands nothing
		return
	if not fallback and (flags[u] & SHELL_FLAGS) != 0 and (flags[u] & (AD.F_RANGED | AD.F_FIXED)) == AD.F_RANGED \
			and (flags[v] & AD.F_AIRBORNE) == 0:
		_fire_shell(u, v, d2)     # v0.2.1 §7.3: a shell; PvP and damage are settled where and when it lands
		return
	if PVPF[faction[u] * AD.FACTION_MAX + faction[v]] != 0 and not _pvp_lands(faction[u], AD.faction_pid(faction[v]), flags[u]):
		ready[u] = maxi(ready[u], now) + (AD.MELEE_FALLBACK_CD if fallback else cdmax[u])   # relations.gd H4:
		fired[u] = now                                                                      # the blow lands nothing
		return
	var sk := -1
	if _sup_tu and (flags[u] & (AD.F_FIXED | AD.F_RANGED)) == (AD.F_FIXED | AD.F_RANGED) and not fallback:
		sk = SUP_ROW + u                     # wire-c H4: an army turret row spends supply's rounds
		if not supply.fire(sk, now):
			ammo[u] = 0                      # dry: no shot (it waits a cooldown; _act then falls back with no rounds)
			ready[u] = maxi(ready[u], now) + cdmax[u]
			return
	var terms := strike_terms(u, v, d2, fallback)
	var hit := terms[0]
	var mult := terms[1]
	var fl := terms[2]
	var dm := dmg[u] * AD.MILLI
	var qg := qual[u]     # v0.2.1 quality grade (0 = no change)
	if qg != 0:
		hit = qual_hit(hit, qg)
		dm = qual_dmg(dm, qg)
	if fallback:
		dm = dm * AD.MELEE_FALLBACK_PCT / 100
	var q := damage_q(dm, hit, AD.counter(cls[u], cls[v]), arm[v] - pen[u], mult, hpmax[v])
	var tot := q + hpf[v]
	var lost := tot >> AD.FRAC_BITS
	hpf[v] = tot & ((1 << AD.FRAC_BITS) - 1)
	hp[v] -= lost
	ready[u] = maxi(ready[u], now) + (AD.MELEE_FALLBACK_CD if fallback else cdmax[u])
	fired[u] = now
	run[u] = 0
	face[u] = Los.dir8(Defs.wrap_delta_sub(x[v], x[u]), y[v] - y[u])
	var ranged := (flags[u] & AD.F_RANGED) != 0 and not fallback
	if ranged:
		if sk >= 0:
			ammo[u] = supply.turret_amount(sk, "ammo")   # wire-c H4: mirror (the view and _act read ammo)
		elif ammomax[u] > 0:
			ammo[u] -= 1
		if sps[u] > 0:
			_suppress(v, sps[u])
	var sv := squad[v]
	if _from_behind(u, v, fl):
		if sv >= 0 and not _flanked(sv):
			shock_squad(sv, AD.REAR_SHOCK)     # a fresh blow from behind shakes the whole squad (once per attack)
		flank_t[v] = now
		if sv >= 0:
			_sqft_set(sv)
		if sv >= 0 and squads.front[sv] >= 0:
			squads.rear_t[sv] = now     # from behind its line (not just the man's back): the squad has foes at its back
	if (fl & 2) != 0 and sv >= 0:
		shock_squad(sv, AD.AMBUSH_SHOCK)
		_alert_squad(sv)
		_why("ambush", sv, AD.AMBUSH_SHOCK, "squad %d struck from concealment" % sv)
	elif (fl & 4) != 0 and sv >= 0:
		shock_squad(sv, AD.CHARGE_SHOCK)
	aware[v] = now + AD.AWARE_TICKS
	if target[v] == -1:
		wait_t[v] = -1     # struck with no target: it looks round at its next think
	_fx(u, v, lost)
	if hp[v] <= 0:
		xp[u] += 10
		_down(v, u)

## Does u's blow on v come from behind v's SQUAD (morale: flanked, rear shock)? From behind its line (army.gd
## _behind_line), struck by a man whose own squad, as a body, stands on that side too (its middle behind the line):
## a flank. A man of the squad it fights head on who slipped round an end or through its ranks is not one, nor a
## man who turned to fight a neighbour's foe in the brawl. Closed ranks and emplacements have no back. A lone man,
## or a squad that has not met its foe yet, uses the man's own facing (strike_terms' rear bit, fl & 1).
func _from_behind(u: int, v: int, fl: int) -> bool:
	var sv := squad[v]
	if sv < 0 or squads.front[sv] < 0:
		return (fl & 1) != 0
	if (flags[v] & AD.F_FIXED) != 0 or FORM_T[squads.form[sv] * FT_N + FT_ALLR] != 0:
		return false
	if not _behind_line(sv, x[u], y[u], v):
		return false
	var su := squad[u]
	return su < 0 or squads.mid_x[su] < 0 or _behind_line(sv, squads.mid_x[su], squads.mid_y[su], v)

## True when a member of squad sq took a blow from behind in the last FLANK_MEMORY ticks: the squad already
## knows it is flanked, so a further rear blow adds no new squad shock (the struck members still feel FLANKED).
func _flanked(sq: int) -> bool:
	if sq >= _sqft.size() or now - _sqft[sq] > AD.FLANK_MEMORY:
		return false
	for w in squads.members[sq]:
		if now - flank_t[w] <= AD.FLANK_MEMORY:
			return true
	return false

## How many members of squad sq took a blow from behind in the last FLANK_MEMORY ticks.
func _flanked_n(sq: int) -> int:
	if sq >= _sqft.size() or now - _sqft[sq] > AD.FLANK_MEMORY:
		return 0
	var c := 0
	for w in squads.members[sq]:
		if now - flank_t[w] <= AD.FLANK_MEMORY:
			c += 1
	return c

## _sqft[sq] = now (grown on demand; new slots read as "never").
func _sqft_set(sq: int) -> void:
	var k := _sqft.size()
	if sq >= k:
		_sqft.resize(sq + 1)
		for i in range(k, sq + 1):
			_sqft[i] = -AD.FLANK_MEMORY - 1
	_sqft[sq] = now

## Strike a wall piece at tile (tx, ty) through the walls hook (breaching). Same maths with struct multiplier.
func strike_wall(u: int, tx: int, ty: int) -> void:
	var w = los.walls
	if w == null:
		return
	if cls[u] == AD.Cls.PLANE:     # navy-n10 (Owen: "Troops + vehicles only"): a plane never hits a wall piece
		ready[u] = maxi(ready[u], now) + cdmax[u]
		fired[u] = now
		return
	if (flags[u] & AD.F_NAVAL) != 0:     # navy-n4 shore rule: a ship reaches a wall piece only within SHORE_RANGE
		var wx := Defs.wrap_delta_sub(tx * AD.SUB + AD.SUB / 2, x[u])
		var wy := ty * AD.SUB + AD.SUB / 2 - y[u]
		if wx * wx + wy * wy > SHORE_R2:
			ready[u] = maxi(ready[u], now) + cdmax[u]
			fired[u] = now
			return
	if walls_by and not calm.is_empty() and squad[u] >= 0 and int(w.pid_at(tx, ty)) >= 0 \
			and _calm_blow(u, AD.player_faction(int(w.pid_at(tx, ty)))):
		return
	var a := int(w.armour_at(tx, ty))
	var hm := int(w.hpmax_at(tx, ty))
	var q := damage_q(dmg[u] * AD.MILLI * strc[u] / 1000, AD.HIT_MAX, 100, a - pen[u], 1000, hm)
	var milli := q >> AD.FRAC_BITS
	var op := int(w.pid_at(tx, ty)) if walls_by and AD.is_player(faction[u]) else -1
	if op >= 0 and PVPF[faction[u] * AD.FACTION_MAX + AD.player_faction(op)] != 0:
		milli = _pvp_struct_milli(faction[u], op, milli, flags[u])   # defences.gd H5 / relations.gd H6 (wire-d): 0 = no landing
	if not walls_by:
		w.damage(tx, ty, milli)   # arena walls (tools/army_scenarios.gd)
	elif milli > 0 and w.damage_by(tx, ty, milli, faction[u]):   # walls.gd hooks: PvP wall protection at damage time
		var df = get(&"defences")   # defences.gd H5 (wire-b8): a broken turret piece takes its gun with it at once
		if df != null:
			df.remove_turret(tx, ty)   # no turret there = a no-op
	ready[u] = maxi(ready[u], now) + cdmax[u]
	fired[u] = now
	face[u] = Los.dir8(Defs.wrap_delta_sub(tx * AD.SUB + AD.SUB / 2, x[u]), ty * AD.SUB + AD.SUB / 2 - y[u])   # it faces the piece it hacks

## u hits player pid's hero (Sim adapter). Hero: 100 hp, no armour, counts as a blade fighter.
func strike_hero(u: int, pid: int = 0) -> void:
	if sim == null:
		return
	if cls[u] == AD.Cls.PLANE:     # navy-n10: planes hit soldiers and vehicles only, never a colonist or hero
		ready[u] = maxi(ready[u], now) + cdmax[u]
		fired[u] = now
		return
	if PVPF[faction[u] * AD.FACTION_MAX + AD.player_faction(pid)] != 0 and not _pvp_lands(faction[u], pid, flags[u]):
		ready[u] = maxi(ready[u], now) + cdmax[u]   # relations.gd H4: another player's hero, the blow lands nothing
		fired[u] = now
		return
	if not calm.is_empty() and squad[u] >= 0 and _calm_blow(u, AD.player_faction(pid)):
		return
	var q := damage_q(dmg[u] * AD.MILLI, clampi(hitb[u] + rank[u] * AD.RANK_HIT, AD.HIT_MIN, AD.HIT_MAX),
		AD.counter(cls[u], AD.Cls.BLADE), -pen[u], 1000, Defs.HERO_HP * AD.MILLI)
	var whole := 0
	if pid == 0:
		hero_frac += q
		whole = hero_frac / (AD.MILLI << AD.FRAC_BITS)
		hero_frac -= whole * (AD.MILLI << AD.FRAC_BITS)
	else:
		if hero_frac_mp.size() < pid:
			hero_frac_mp.resize(pid)
		var f := hero_frac_mp[pid - 1] + q
		whole = f / (AD.MILLI << AD.FRAC_BITS)
		hero_frac_mp[pid - 1] = f - whole * (AD.MILLI << AD.FRAC_BITS)
	ready[u] = maxi(ready[u], now) + cdmax[u]
	fired[u] = now
	if whole > 0:
		_hurt_hero(pid, whole, "a %s" % String(AD.UNITS[kind[u]].id).replace("_", " "))

## Damage to player pid's hero. The acting player's goes through Sim.hurt_hero (shared phases: player 0).
## Another player's: Sim.hurt_hero's rules applied to that player's Hero here (safe: only the acting player's
## hero is mirrored in Sim's compat fields). Hand-off to MP-CORE: a `pid` on Sim.hurt_hero replaces this copy.
func _hurt_hero(pid: int, dmg_hp: int, cause: String) -> void:
	if pid == sim.acting:
		sim.hurt_hero(dmg_hp, cause)
		return
	var p = sim.players[pid]
	var h = p.hero
	if h.down > 0 or dmg_hp <= 0 or Defs.hero_safe(h.guard) or not p.present:
		return
	h.hp -= dmg_hp
	h.calm = 0
	if h.hp <= 0:
		h.hp = 0
		h.down = Defs.HERO_RESPAWN_TICKS
		h.gather = -1
		h.work = 0
		h.cold = 0
		sim.event("You were knocked out by %s." % cause, pid)   # lane fs-fix-ui: the HUD holds the one countdown
		if p.explore != null:
			p.explore.knocked_out(h.x / Defs.SUB, h.y / Defs.SUB)

## A sudden shock to squad sq (ambush, charge, rear blow, leader down): it adds to the squad's decaying shock
## (which lowers every member's morale target) and SHOCK_NOW_PCT of what was added drops current morale at once.
func shock_squad(sq: int, amount: int) -> void:
	var before: int = squads.shock[sq]
	squads.add_shock(sq, amount)
	var drop: int = (squads.shock[sq] - before) * AD.SHOCK_NOW_PCT / 100
	if drop <= 0:
		return
	for w in squads.members[sq]:
		if (flags[w] & AD.F_NO_ROUT) == 0 and state[w] != AD.St.DOWNED:
			morale[w] = maxi(0, morale[w] - drop)

func _suppress(v: int, amount: int) -> void:
	var sv := squad[v]
	var pct := 100 if sv < 0 else FORM_T[squads.form[sv] * FT_N + FT_SUPP]
	var add := amount * pct / 100
	if add <= 0:
		return
	var fv := faction[v]
	var xv := x[v]
	var yv := y[v]
	var r2 := AD.SUPP_RADIUS * AD.SUPP_RADIUS
	# the fine hash cells (4 tiles) that reach the SUPP_RADIUS disc around v
	var head: PackedInt32Array = spatial.fhead
	var nxt: PackedInt32Array = spatial.fnxt
	var sh: int = SP_FSHIFT
	var msk: int = SP_FMASK
	var bt: int = SP_BITS
	var fb: int = fv << SP_FBITS     # only v's own faction's fine chains
	var cx := xv >> sh
	var cy := yv >> sh
	var fx := xv - (cx << sh)
	var fy := yv - (cy << sh)
	var rr := (AD.SUPP_RADIUS + (1 << sh) - 1) >> sh
	for oy in range(-rr, rr + 1):
		var ey := 0
		if oy > 0:
			ey = (oy << sh) - fy
		elif oy < 0:
			ey = fy - ((oy + 1) << sh) + 1
		ey *= ey
		if ey > r2:
			continue
		var row := fb | (((cy + oy) & msk) << bt)
		# the cells of this row that reach the disc form one run of ox: |near edge| <= s = isqrt(r2 - ey) (see _pick)
		var s := int(sqrt(float(r2 - ey)))
		var hi := (s + fx) >> sh
		if hi > rr:
			hi = rr
		var lo := ((s - fx - 1) >> sh) + 1
		lo = -rr if lo > rr else -lo
		for ox in range(lo, hi + 1):
			var w := head[row | ((cx + ox) & msk)]
			while w >= 0:
				if state[w] != AD.St.DOWNED:
					var dx := x[w] - xv
					if dx > HALF_W or dx <= -HALF_W:
						dx = Defs.wrap_delta_sub(x[w], xv)
					var dy := y[w] - yv
					if dx * dx + dy * dy <= r2:
						supp[w] = mini(AD.SUPP_MAX, supp[w] + add)
				w = nxt[w]

func _alert_squad(sq: int) -> void:
	var mem: PackedInt32Array = squads.members[sq]
	var until := now + AD.AWARE_TICKS
	for w in mem:
		if aware[w] < until:
			aware[w] = until

func _fx(u: int, v: int, milli: int) -> void:
	if fx.size() < FX_RING * 4:
		fx.resize(FX_RING * 4)
	var i := (fx_head % FX_RING) * 4
	fx[i] = now; fx[i + 1] = u; fx[i + 2] = v; fx[i + 3] = milli
	fx_head += 1

func _why(cause: String, sq: int, bp: int, evidence: String) -> void:
	log_why.append({"cause": cause, "sq": sq, "bp": bp, "evidence": evidence, "tick": now})
	if log_why.size() > 64:
		log_why.pop_front()

## Is a foe at SUB (ax, ay) behind squad sq's line, for its member w? Overridden by army.gd (squad geometry).
func _behind_line(_sq: int, _ax: int, _ay: int, _w: int) -> bool:
	return false

## v reached 0 hp: player soldiers go down (knocked out), everyone else dies. Overridden by army.gd.
func _down(_v: int, _by: int) -> void:
	pass
