extends RefCounted
## Army defs for v0.2.1 (army-modern, lane L1): the appended unit rows, classes, flags, the 12 x 12 counter
## matrix and the arms quality constants. Pure data checks (no Sim): old v0.2.0 rows, classes, flags and
## counter cells are unchanged (snapshot from lane/v020-int 99c28194), every new row's damage through damage_q
## obeys the floor and the 30 % cap, nothing overflows at 2000 units, and every kit is at most 3 valid arms ids.

const AD = preload("res://sim/army/army_defs.gd")
const Combat = preload("res://sim/army/combat.gd")

const I31 := 1 << 31
const I62 := 1 << 62

## v0.2.0 rows: id, cls, hp, arm, dmg, cd, rng, pen, hit, spd, supp, ammo, slots, sight, threat, struct, flags.
const OLD_ROWS := [
	["militia", 0, 100, 20, 11, 24, 20, 0, 7500, 100, 0, 0, 4, 12, 3, 400, 0],
	["guard", 1, 110, 60, 15, 20, 15, 10, 7500, 90, 0, 0, 4, 12, 3, 400, 0],
	["swordsman", 1, 100, 20, 13, 22, 15, 5, 7500, 100, 0, 0, 4, 12, 3, 400, 0],
	["archer", 2, 90, 20, 9, 36, 90, 10, 6500, 100, 2, 30, 4, 13, 3, 300, 1],
	["rifleman", 3, 100, 20, 18, 45, 120, 40, 7000, 100, 4, 30, 4, 14, 3, 400, 1],
	["rider", 4, 130, 30, 14, 24, 15, 0, 7500, 200, 0, 0, 6, 14, 3, 600, 132],
	["medic", 5, 90, 20, 4, 30, 10, 0, 7000, 110, 0, 0, 4, 12, 1, 200, 256],
	["bandit_thug", 1, 100, 0, 15, 24, 15, 0, 7500, 100, 0, 0, 4, 12, 3, 400, 0],
	["bandit_archer", 2, 80, 0, 8, 36, 80, 5, 6500, 100, 2, 30, 4, 12, 3, 300, 1],
	["bandit_sapper", 1, 70, 0, 10, 20, 10, 0, 7500, 95, 0, 0, 4, 12, 2, 6000, 32],
	["bandit_boss", 1, 150, 40, 16, 24, 15, 10, 7500, 95, 0, 0, 4, 13, 3, 400, 64],
	["bandit_rider", 4, 120, 20, 13, 24, 15, 0, 7500, 190, 0, 0, 6, 14, 3, 600, 132],
	["brute", 6, 220, 20, 18, 30, 15, 0, 7500, 90, 0, 0, 8, 12, 3, 3000, 22],
	["swarmer", 7, 30, 0, 5, 15, 10, 0, 7500, 140, 0, 0, 4, 12, 2, 500, 18],
	["gun_turret", 8, 250, 60, 10, 8, 110, 20, 7000, 0, 6, 300, 8, 12, 3, 300, 15],
	["arc_turret", 8, 200, 40, 14, 15, 70, 100, 8000, 0, 8, 0, 8, 8, 3, 300, 15],
]
const OLD_KEYS := ["hp", "arm", "dmg", "cd", "rng", "pen", "hit", "spd", "supp", "ammo", "slots", "sight", "threat", "struct", "flags"]
const OLD_COUNTER := [
	[100, 85, 120, 120, 180, 120, 130, 100, 60],
	[125, 100, 150, 150, 90, 130, 100, 110, 70],
	[130, 120, 100, 100, 70, 110, 100, 80, 60],
	[130, 130, 110, 100, 120, 110, 110, 90, 70],
	[60, 100, 180, 170, 100, 150, 90, 120, 60],
	[100, 100, 100, 100, 100, 100, 100, 100, 60],
	[100, 100, 120, 120, 100, 120, 100, 100, 80],
	[100, 90, 120, 120, 100, 120, 100, 100, 60],
	[110, 110, 110, 110, 120, 110, 110, 100, 100],
]
const OLD_CLS_NAMES := ["spear", "blade", "archer", "rifle", "cavalry", "medic", "beast", "swarm", "fixed"]

## army-modern 5: the 3 new columns of the old rows, then the 3 new rows.
const NEW_COLS := [[60, 140, 110], [60, 150, 120], [60, 110, 100], [70, 120, 110], [60, 160, 130], [60, 100, 100],
	[80, 120, 110], [60, 120, 110], [110, 110, 110]]
const NEW_ROWS := [
	[140, 140, 140, 130, 150, 120, 130, 160, 130, 100, 150, 90],
	[120, 120, 130, 130, 110, 120, 110, 150, 170, 80, 110, 120],
	[70, 70, 80, 80, 120, 80, 120, 60, 150, 180, 120, 90],
]
## army-modern 4: id -> [era, kit]. Every row of the plan, including the kits given to the old rows.
const KITS := {
	"militia": [0, []], "guard": [0, [0, 3]], "swordsman": [0, [1]], "archer": [0, [4, 18]], "rifleman": [1, [6, 19]],
	"rider": [0, [0]], "medic": [0, []], "axeman": [0, [2]], "crossbowman": [0, [5, 18]], "rifler": [1, [7, 19]],
	"dragoon": [1, [8, 1, 19]], "grenadier": [1, [9]], "cannon": [1, [10, 20]], "mortar": [1, [11, 20]],
	"trooper": [2, [12, 21]], "machine_gunner": [2, [13, 21]], "sniper": [2, [14, 21]], "rocket_soldier": [2, [15, 22]],
	"engineer": [2, []], "artillery": [2, [16, 20]], "armored_car": [2, [23, 21]], "apc": [2, [24, 21]],
	"light_tank": [2, [25, 20]], "heavy_tank": [2, [26, 20]], "sp_artillery": [2, [27, 20]],
	"bandit_musket": [1, []], "bandit_bomber": [1, []], "bandit_gunner": [2, []], "bandit_technical": [2, []],
}
const NEW_KEYS := ["era", "kit", "crew", "fuelmax", "splash", "mover", "carry"]

static func _q(ra: Dictionary, rd: Dictionary, dmg_bp: int = 0, hit_add: int = 0) -> int:
	var dm := int(ra.dmg) * AD.MILLI * (10000 + dmg_bp) / 10000
	var hit := clampi(int(ra.hit) + hit_add, AD.HIT_MIN, AD.HIT_MAX)
	return Combat.damage_q(dm, hit, AD.counter(int(ra.cls), int(rd.cls)), int(rd.arm) - int(ra.pen), 1000, int(rd.hp) * AD.MILLI)

func test_army_defs_modern_old_rows_unchanged(t) -> void:
	t.check(AD.KIND_COUNT_V020 == OLD_ROWS.size(), "v0.2.0 kind count %d" % AD.KIND_COUNT_V020)
	var bad := 0
	for k in OLD_ROWS.size():
		var o: Array = OLD_ROWS[k]
		var r: Dictionary = AD.UNITS[k]
		if r.id != o[0] or AD.kind_index(o[0]) != k or int(r.cls) != int(o[1]):
			bad += 1
			t.check(false, "kind %d is %s (cls %d), was %s (cls %d)" % [k, r.id, int(r.cls), o[0], o[1]])
		for i in OLD_KEYS.size():
			if int(r[OLD_KEYS[i]]) != int(o[i + 2]):
				bad += 1
				t.check(false, "%s.%s = %d, was %d" % [o[0], OLD_KEYS[i], int(r[OLD_KEYS[i]]), o[i + 2]])
	t.check(bad == 0, "%d old row values changed" % bad)
	# classes, names and flags keep their values
	t.check(AD.Cls.SPEAR == 0 and AD.Cls.BLADE == 1 and AD.Cls.ARCHER == 2 and AD.Cls.RIFLE == 3 and AD.Cls.CAVALRY == 4
		and AD.Cls.MEDIC == 5 and AD.Cls.BEAST == 6 and AD.Cls.SWARM == 7 and AD.Cls.FIXED == 8, "old Cls values")
	for c in OLD_CLS_NAMES.size():
		t.check(AD.CLS_NAMES[c] == OLD_CLS_NAMES[c], "class name %d" % c)
	t.check(AD.F_RANGED == 1 and AD.F_NO_ROUT == 2 and AD.F_BIG == 4 and AD.F_FIXED == 8 and AD.F_FINISHER == 16
		and AD.F_BREACHER == 32 and AD.F_LEADER == 64 and AD.F_CHARGE == 128 and AD.F_HEALER == 256, "old flag bits")
	# old counter cells, through the table, counter() and combat's flat CTR (strided by the new CLS_COUNT)
	var cbad := 0
	for a in OLD_COUNTER.size():
		for d in OLD_COUNTER.size():
			var v: int = OLD_COUNTER[a][d]
			if int(AD.COUNTER[a][d]) != v or AD.counter(a, d) != v or Combat.CTR[a * AD.CLS_COUNT + d] != v:
				cbad += 1
				t.check(false, "counter %s vs %s = %d / %d / %d, was %d" % [OLD_CLS_NAMES[a], OLD_CLS_NAMES[d],
					int(AD.COUNTER[a][d]), AD.counter(a, d), Combat.CTR[a * AD.CLS_COUNT + d], v])
	t.check(cbad == 0, "%d old counter cells changed" % cbad)

func test_army_defs_modern_classes_and_flags(t) -> void:
	t.check(AD.Cls.ARMOR == 9 and AD.Cls.ARTY == 10 and AD.Cls.AT == 11, "ARMOR/ARTY/AT = 9/10/11")
	t.check(AD.CLS_COUNT == 14 and AD.Cls.size() == 14 and AD.CLS_NAMES.size() == 14, "14 classes (navy/air N1 appended SHIP, PLANE)")
	var nf := [AD.F_SPLASH, AD.F_INDIRECT, AD.F_VEHICLE, AD.F_CREW, AD.F_REPAIR, AD.F_AA]
	t.check(nf == [512, 1024, 2048, 4096, 8192, 16384], "new flag bits %s" % [nf])
	var seen := 0
	for f: int in nf + [AD.F_RANGED, AD.F_NO_ROUT, AD.F_BIG, AD.F_FIXED, AD.F_FINISHER, AD.F_BREACHER, AD.F_LEADER, AD.F_CHARGE, AD.F_HEALER, AD.F_WHEELS]:
		t.check(f > 0 and (f & (f - 1)) == 0 and (seen & f) == 0, "flag %d is a fresh single bit" % f)
		seen |= f
	t.check(AD.ARMS_COUNT == 35 and AD.Arm.size() == 35, "35 arms ids (navy/air N1 appended 28..34)")
	t.check(AD.Arm.SPEAR == 0 and AD.Arm.CROSSBOW == 5 and AD.Arm.MUSKET == 6 and AD.Arm.MORTAR == 11
		and AD.Arm.ASSAULT_RIFLE == 12 and AD.Arm.LANDMINE == 17 and AD.Arm.ARROWS == 18 and AD.Arm.ROCKETS == 22
		and AD.Arm.ARMORED_CAR == 23 and AD.Arm.SP_ARTILLERY == 27, "arms ids match army-modern 3.2")
	t.check(AD.QUAL_GRADES == 3 and AD.QUAL_HIT == [0, 300, 600] and AD.QUAL_DMG == [0, 500, 1000]
		and AD.QUAL_HP_VEH == [0, 500, 1000], "quality bp by grade")
	t.check(AD.qual_bp(AD.QUAL_DMG, 2) == 1000 and AD.qual_bp(AD.QUAL_HIT, 9) == 600 and AD.qual_bp(AD.QUAL_HIT, -1) == 0, "qual_bp clamps")

func test_army_defs_modern_rows(t) -> void:
	t.check(AD.UNITS.size() == AD.KIND_COUNT and AD.KIND_COUNT == 45, "UNITS %d == KIND_COUNT %d == 45" % [AD.UNITS.size(), AD.KIND_COUNT])
	var ids := {}
	for k in AD.UNITS.size():
		var r: Dictionary = AD.UNITS[k]
		var id: String = r.id
		t.check(not ids.has(id), "unique id %s" % id)
		ids[id] = k
		for key in NEW_KEYS:
			t.check(r.has(key), "%s has %s" % [id, key])
		var kit: Array = r.get("kit", [])
		t.check(kit.size() <= AD.KIT_MAX, "%s kit size %d <= 3" % [id, kit.size()])
		for a in kit:
			t.check(typeof(a) == TYPE_INT and int(a) >= 0 and int(a) < AD.ARMS_COUNT, "%s kit id %s < ARMS_COUNT" % [id, a])
		var era := AD.era_of(k)
		t.check(era >= 0 and era < AD.ERA_COUNT, "%s era %d" % [id, era])
		var fl := int(r.flags)
		var mover := int(r.get("mover", 0))
		t.check(mover >= AD.Mover.FOOT and mover <= AD.Mover.FLY, "%s mover %d" % [id, mover])
		# F_CREW means crew > 0; the bandit technical has 2 crew but no F_CREW (army-modern 4 table: no bail-out)
		t.check(((fl & AD.F_CREW) != 0) == (int(r.get("crew", 0)) > 0) or id == "bandit_technical", "%s F_CREW iff crew" % id)
		t.check(((fl & AD.F_SPLASH) != 0) == (int(r.get("splash", 0)) > 0), "%s F_SPLASH iff splash" % id)
		t.check(int(r.get("splash", 0)) * AD.SUB / 10 <= AD.SPLASH_R_MAX, "%s splash radius <= 2 tiles" % id)
		t.check(((fl & AD.F_VEHICLE) != 0) == (mover != AD.Mover.FOOT), "%s F_VEHICLE iff not on foot" % id)
		if (fl & AD.F_VEHICLE) != 0 and k < AD.KIND_COUNT_V021:   # navy/air rows are SHIP/PLANE (test_navy_defs)
			t.check((fl & AD.F_BIG) != 0 and (int(r.cls) == AD.Cls.ARMOR or int(r.cls) == AD.Cls.ARTY), "%s vehicle is big armour/arty" % id)
		if (fl & AD.F_INDIRECT) != 0:
			t.check((fl & AD.F_RANGED) != 0 and int(r.cls) == AD.Cls.ARTY, "%s indirect is ranged artillery" % id)
		if k >= AD.KIND_COUNT_V020 and k < AD.KIND_COUNT_V021:
			t.check(KITS.has(id) or id.begins_with("bandit_"), "%s is a planned row" % id)
	for id: String in KITS:
		var k := AD.kind_index(id)
		t.check(k >= 0, "%s exists" % id)
		if k >= 0:
			t.check(AD.era_of(k) == int(KITS[id][0]) and AD.kit_of(k) == KITS[id][1], "%s era %d kit %s (want %s)" % [id, AD.era_of(k), AD.kit_of(k), KITS[id]])
	t.check(AD.kit_of(AD.kind_index("militia")).is_empty(), "militia kit empty (12 E)")
	t.check(AD.UNITS[AD.kind_index("heavy_tank")].fuelmax == 600 and AD.UNITS[AD.kind_index("apc")].carry == 8
		and AD.UNITS[AD.kind_index("artillery")].crew == 4 and AD.UNITS[AD.kind_index("sp_artillery")].splash == 20, "spot values")
	t.check(int(AD.UNITS[AD.kind_index("engineer")].flags) == AD.F_REPAIR and int(AD.UNITS[AD.kind_index("rocket_soldier")].cls) == AD.Cls.AT, "engineer, rocket soldier")

func test_army_defs_modern_counter_12(t) -> void:
	# the 12 x 12 land block; navy/air N1 widened the table to CLS_COUNT (test_navy_defs checks the new cells)
	t.check(AD.COUNTER.size() == AD.CLS_COUNT, "counter rows == CLS_COUNT")
	var bad := 0
	for a in 12:
		t.check((AD.COUNTER[a] as Array).size() == AD.CLS_COUNT, "counter row %d has CLS_COUNT cells" % a)
		for d in 12:
			var raw := int(AD.COUNTER[a][d])
			var want: int = NEW_COLS[a][d - 9] if a < 9 and d >= 9 else (NEW_ROWS[a - 9][d] if a >= 9 else OLD_COUNTER[a][d])
			if raw < AD.COUNTER_MIN or raw > AD.COUNTER_MAX or raw != want or AD.counter(a, d) != raw or Combat.CTR[a * AD.CLS_COUNT + d] != raw:
				bad += 1
				t.check(false, "counter %s vs %s = %d (want %d, 60..180)" % [AD.CLS_NAMES[a], AD.CLS_NAMES[d], raw, want])
	t.check(bad == 0, "%d counter cells wrong" % bad)
	t.check(Combat.CTR.size() == AD.CLS_COUNT * AD.CLS_COUNT, "flat CTR is CLS_COUNT x CLS_COUNT")

## army-modern 4 "Do the numbers obey": the floor (35 %) and the cap (30 % of max hp) hold for every pair with a
## new row on either side, also at Superior quality; no one-shots.
func test_army_defs_modern_damage_floor_cap(t) -> void:
	var bad := 0
	var pairs := 0
	for ka in AD.UNITS.size():
		for kd in AD.UNITS.size():
			if ka < AD.KIND_COUNT_V020 and kd < AD.KIND_COUNT_V020:
				continue
			# navy/air N1 rows never fight before N3 balances them (two have no gun at all)
			if ka >= AD.KIND_COUNT_V021 or kd >= AD.KIND_COUNT_V021:
				continue
			var ra: Dictionary = AD.UNITS[ka]
			var rd: Dictionary = AD.UNITS[kd]
			var hpm := int(rd.hp) * AD.MILLI
			var cap := (hpm * AD.HIT_CAP_PCT / 100) << AD.FRAC_BITS
			for g in AD.QUAL_GRADES:
				var dbp := AD.qual_bp(AD.QUAL_DMG, g)
				var q := _q(ra, rd, dbp, AD.qual_bp(AD.QUAL_HIT, g))
				var dm := int(ra.dmg) * AD.MILLI * (10000 + dbp) / 10000
				var hit := clampi(int(ra.hit) + AD.qual_bp(AD.QUAL_HIT, g), AD.HIT_MIN, AD.HIT_MAX)
				var fq := ((dm << AD.FRAC_BITS) * hit / 10000) * AD.MULT_FLOOR / 1000
				pairs += 1
				if q <= 0 or q > cap or q < mini(fq, cap) or (hpm << AD.FRAC_BITS) <= 3 * q:
					bad += 1
					if bad <= 8:
						t.check(false, "%s -> %s g%d: q %d floor %d cap %d" % [ra.id, rd.id, g, q, fq, cap])
	t.check(bad == 0, "%d of %d pairs break the floor/cap/no-one-shot rule" % [bad, pairs])
	# the worked examples
	var mil: Dictionary = AD.UNITS[AD.kind_index("militia")]
	var ht: Dictionary = AD.UNITS[AD.kind_index("heavy_tank")]
	var rs: Dictionary = AD.UNITS[AD.kind_index("rocket_soldier")]
	var fl := ((11 * AD.MILLI << AD.FRAC_BITS) * 7500 / 10000) * 350 / 1000
	t.check(_q(mil, ht) == fl, "militia vs heavy tank sits on the floor: %d == %d (3.9 hp at 100 %% hit)" % [_q(mil, ht), fl])
	var rq := ((250 * AD.MILLI << AD.FRAC_BITS) * 6000 / 10000) * 1800 / 1000
	t.check(_q(rs, ht) == rq, "rocket vs heavy tank: counter 180, pen cancels armour: %d == %d" % [_q(rs, ht), rq])
	var tr: Dictionary = AD.UNITS[AD.kind_index("trooper")]
	var sn: Dictionary = AD.UNITS[AD.kind_index("sniper")]
	t.check(_q(sn, tr, 1000, 600) == (int(tr.hp) * AD.MILLI * 30 / 100) << AD.FRAC_BITS, "sniper vs trooper is capped (4 hits)")

## Stored per-unit fields are int32 (PackedInt32Array); sums over 2000 units are 64-bit and stay exact.
func test_army_defs_modern_no_overflow_2000(t) -> void:
	var n := 2000
	var hp32 := PackedInt32Array()
	hp32.resize(n)
	var hp_sum := 0
	var hp_want := 0
	var str_sum := 0
	var str_want := 0
	var maxq := 0
	for k in AD.UNITS.size():
		var r: Dictionary = AD.UNITS[k]
		t.check(int(r.dmg) <= 1000 and int(r.hp) * AD.MILLI * (10000 + AD.QUAL_HP_VEH[2]) / 10000 < I31, "%s dmg <= 1000, hp milli fits int32" % r.id)
		var cap := (int(r.hp) * AD.MILLI * (10000 + AD.QUAL_HP_VEH[2]) / 10000 * AD.HIT_CAP_PCT / 100) << AD.FRAC_BITS
		t.check(cap < I31, "%s cap q %d fits int32" % [r.id, cap])
		var dmq := (int(r.dmg) * AD.MILLI * 11000 / 10000) << AD.FRAC_BITS
		t.check(dmq * AD.HIT_MAX < I62 and dmq * AD.HIT_MAX / 10000 * AD.COUNTER_MAX * 10 < I62, "%s damage_q steps fit" % r.id)
	for u in n:
		var k := u % AD.UNITS.size()
		var r: Dictionary = AD.UNITS[k]
		var hpm := int(r.hp) * AD.MILLI * (10000 + AD.QUAL_HP_VEH[2]) / 10000
		hp32[u] = hpm
		hp_sum += hp32[u]
		hp_want += hpm
		# morale.gd side strength: (hit x 1024 >> 10) x dmg x TPS / cd x counter / 100, summed over a side
		var s := (AD.HIT_MAX * 1024 >> 10) * int(r.dmg) * 11 / 10 * AD.TPS / maxi(1, int(r.cd)) * AD.COUNTER_MAX / 100
		str_sum += s
		str_want += s
		for kd in [AD.kind_index("heavy_tank"), AD.kind_index("militia")]:
			maxq = maxi(maxq, _q(r, AD.UNITS[kd], 1000, 600))
	t.check(hp_sum == hp_want and hp_sum > 0 and hp_sum < I62, "2000 units' hp sum exact: %d" % hp_sum)
	t.check(str_sum == str_want and str_sum > 0 and str_sum < I62, "2000 units' strength sum exact: %d" % str_sum)
	t.check(maxq > 0 and maxq < I31, "largest single hit q %d fits int32" % maxq)
