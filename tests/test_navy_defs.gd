extends RefCounted
## Navy/air N1 (navy-air-plan 2.1): definitions only. The SHIP and PLANE classes, the counter table widened to
## 14 x 14 with every old land cell unchanged, the seven appended unit rows (ids 38-44), their flags and movers, the
## seven appended arms ids (hull, gun, engine, airframe parts; 28-34), and the three navy/air tech nodes. Nothing
## here is recruitable yet (N5), every node is part of unlock_all(true) (navy-n14), and a save only names a node once it is researched.

const AD = preload("res://sim/army/army_defs.gd")
const Combat = preload("res://sim/army/combat.gd")
const ArmsS = preload("res://sim/army/arms.gd")
const Tech = preload("res://sim/tech.gd")
const Defs = preload("res://sim/defs.gd")
const B = preload("res://sim/army/barracks.gd")

const NEW_IDS := ["patrol_boat", "destroyer", "landing_craft", "scout_plane", "fighter", "bomber", "air_transport"]

## The 12 x 12 table as shipped before N1 (base 0113b1ca), hard-coded so a later edit can't move a land cell.
const OLD_12 := [
	[100,  85, 120, 120, 180, 120, 130, 100,  60,  60, 140, 110],   # SPEAR
	[125, 100, 150, 150,  90, 130, 100, 110,  70,  60, 150, 120],   # BLADE
	[130, 120, 100, 100,  70, 110, 100,  80,  60,  60, 110, 100],   # ARCHER
	[130, 130, 110, 100, 120, 110, 110,  90,  70,  70, 120, 110],   # RIFLE
	[ 60, 100, 180, 170, 100, 150,  90, 120,  60,  60, 160, 130],   # CAVALRY
	[100, 100, 100, 100, 100, 100, 100, 100,  60,  60, 100, 100],   # MEDIC
	[100, 100, 120, 120, 100, 120, 100, 100,  80,  80, 120, 110],   # BEAST
	[100,  90, 120, 120, 100, 120, 100, 100,  60,  60, 120, 110],   # SWARM
	[110, 110, 110, 110, 120, 110, 110, 100, 100, 110, 110, 110],   # FIXED
	[140, 140, 140, 130, 150, 120, 130, 160, 130, 100, 150,  90],   # ARMOR
	[120, 120, 130, 130, 110, 120, 110, 150, 170,  80, 110, 120],   # ARTY
	[ 70,  70,  80,  80, 120,  80, 120,  60, 150, 180, 120,  90],   # AT
]
## The N1 cells: each land row's [vs SHIP, vs PLANE], then the SHIP and PLANE rows.
const NEW_COLS := [[80, 60], [80, 60], [90, 70], [100, 90], [70, 60], [80, 60], [80, 60], [80, 60],
	[100, 100], [100, 60], [130, 60], [120, 60]]
const SHIP_ROW := [100, 100, 100, 100, 100, 100, 100, 100, 100, 70, 100, 100, 100, 60]
const PLANE_ROW := [110, 110, 110, 110, 110, 110, 105, 105, 95, 85, 105, 100, 100, 100]

func test_navy_defs_classes_and_counter(t) -> void:
	t.check(AD.Cls.SHIP == 12 and AD.Cls.PLANE == 13 and AD.CLS_COUNT == 14, "SHIP 12, PLANE 13, 14 classes")
	t.check(AD.CLS_NAMES[12] == "ship" and AD.CLS_NAMES[13] == "plane", "class names")
	t.check(AD.Mover.FOOT == 0 and AD.Mover.WHEELED == 1 and AD.Mover.TRACKED == 2 and AD.Mover.SHIP == 3 and AD.Mover.FLY == 4,
		"Mover appended SHIP 3, FLY 4")
	t.check(AD.COUNTER.size() == 14, "14 counter rows")
	var bad := 0
	for a in 14:
		t.check((AD.COUNTER[a] as Array).size() == 14, "counter row %d has 14 cells" % a)
		for d in 14:
			var want: int
			if a == AD.Cls.SHIP:
				want = SHIP_ROW[d]
			elif a == AD.Cls.PLANE:
				want = PLANE_ROW[d]
			elif d >= 12:
				want = NEW_COLS[a][d - 12]
			else:
				want = OLD_12[a][d]
			var raw := int(AD.COUNTER[a][d])
			if raw != want or raw < AD.COUNTER_MIN or raw > AD.COUNTER_MAX or AD.counter(a, d) != raw \
					or Combat.CTR[a * AD.CLS_COUNT + d] != raw:
				bad += 1
				t.check(false, "counter %s vs %s = %d (want %d, 60..180)" % [AD.CLS_NAMES[a], AD.CLS_NAMES[d], raw, want])
	t.check(bad == 0, "%d counter cells wrong" % bad)
	t.check(Combat.CTR.size() == 196, "flat CTR is 14 x 14")

func test_navy_defs_flags(t) -> void:
	t.check(AD.F_NAVAL == 65536 and AD.F_AIRBORNE == 131072 and AD.F_SHORE_FIRE == 262144 and AD.F_LANDING == 524288
		and AD.F_ASM_BOMB == 1048576, "new flag bits")
	var all := [AD.F_RANGED, AD.F_NO_ROUT, AD.F_BIG, AD.F_FIXED, AD.F_FINISHER, AD.F_BREACHER, AD.F_LEADER, AD.F_CHARGE,
		AD.F_HEALER, AD.F_SPLASH, AD.F_INDIRECT, AD.F_VEHICLE, AD.F_CREW, AD.F_REPAIR, AD.F_AA, AD.F_WHEELS,
		AD.F_NAVAL, AD.F_AIRBORNE, AD.F_SHORE_FIRE, AD.F_LANDING, AD.F_ASM_BOMB]
	var seen := 0
	for f: int in all:
		t.check(f > 0 and (f & (f - 1)) == 0 and (seen & f) == 0, "flag %d is a fresh single bit" % f)
		seen |= f
	# every F_ constant in the script is one of the above (a new flag must join this list)
	var cmap: Dictionary = (AD as Script).get_script_constant_map()
	for name: String in cmap:
		if name.begins_with("F_") and typeof(cmap[name]) == TYPE_INT:
			t.check(all.has(int(cmap[name])), "%s listed in the flag check" % name)

func test_navy_defs_rows(t) -> void:
	t.check(AD.KIND_COUNT == 45 and AD.UNITS.size() == 45 and AD.KIND_COUNT_V021 == 38, "45 kinds, land rows 0..37")
	for i in NEW_IDS.size():
		t.check(AD.kind_index(NEW_IDS[i]) == 38 + i, "%s is kind %d" % [NEW_IDS[i], 38 + i])
	for k in range(AD.KIND_COUNT_V021, AD.KIND_COUNT):
		var r: Dictionary = AD.UNITS[k]
		var id: String = r.id
		var fl := int(r.flags)
		var ship := int(r.cls) == AD.Cls.SHIP
		t.check(ship or int(r.cls) == AD.Cls.PLANE, "%s is SHIP or PLANE" % id)
		t.check(AD.era_of(k) == 2, "%s is era 2" % id)
		t.check((fl & AD.F_VEHICLE) != 0 and (fl & AD.F_CREW) != 0 and int(r.crew) > 0 and (fl & AD.F_NO_ROUT) != 0,
			"%s is a crewed vehicle that never routs" % id)
		if ship:
			t.check((fl & AD.F_NAVAL) != 0 and (fl & AD.F_AIRBORNE) == 0 and int(r.mover) == AD.Mover.SHIP, "%s sails" % id)
		else:
			t.check((fl & AD.F_AIRBORNE) != 0 and (fl & AD.F_NAVAL) == 0 and int(r.mover) == AD.Mover.FLY, "%s flies" % id)
		t.check(((fl & AD.F_RANGED) != 0) == (int(r.dmg) > 0 and id != "bomber"), "%s ranged iff it has a gun (the bomber drops)" % id)
		t.check(((fl & AD.F_SPLASH) != 0) == (int(r.splash) > 0), "%s F_SPLASH iff splash" % id)
		t.check(((fl & AD.F_LANDING) != 0) == (id == "landing_craft"), "%s F_LANDING only on the landing craft" % id)
		t.check(((fl & AD.F_ASM_BOMB) != 0) == (id == "bomber"), "%s F_ASM_BOMB only on the bomber" % id)
		t.check(((fl & AD.F_SHORE_FIRE) != 0) == (id == "destroyer"), "%s F_SHORE_FIRE only on the destroyer" % id)
		t.check(((fl & AD.F_AA) != 0) == (id == "destroyer" or id == "fighter"), "%s F_AA only on destroyer and fighter" % id)
		t.check((int(r.carry) > 0) == (id == "landing_craft" or id == "air_transport"), "%s carries only if a transport" % id)
		var kit: Array = AD.kit_of(k)
		t.check(kit.size() >= 2 and kit.size() <= AD.KIT_MAX, "%s kit size %d" % [id, kit.size()])
		for a in kit:
			t.check(int(a) >= 0 and int(a) < AD.ARMS_COUNT, "%s kit id %d" % [id, int(a)])
	t.check(AD.kit_of(AD.kind_index("destroyer")) == [AD.Arm.HULL_HEAVY, AD.Arm.NAVAL_GUN, AD.Arm.ENGINE_MARINE]
		and AD.kit_of(AD.kind_index("bomber")) == [AD.Arm.AIRFRAME, AD.Arm.AERO_ENGINE, AD.Arm.BOMB_RACK], "spot kits")
	# the land rows did not move
	t.check(AD.kind_index("bandit_technical") == 37 and AD.kind_index("militia") == 0 and AD.kind_index("sp_artillery") >= 16,
		"old kinds keep their ids")
	for k in AD.KIND_COUNT_V021:
		t.check(int(AD.UNITS[k].cls) < 12 and int(AD.UNITS[k].get("mover", 0)) <= AD.Mover.TRACKED
			and (int(AD.UNITS[k].flags) & (AD.F_NAVAL | AD.F_AIRBORNE | AD.F_SHORE_FIRE | AD.F_LANDING | AD.F_ASM_BOMB)) == 0,
			"land row %s untouched by N1 flags/classes" % AD.UNITS[k].id)

func test_navy_defs_arms_ids(t) -> void:
	t.check(ArmsS.ARMS_COUNT == 35 and AD.ARMS_COUNT == 35, "35 arms ids")
	var want := ["HULL_LIGHT", "HULL_HEAVY", "NAVAL_GUN", "ENGINE_MARINE", "AIRFRAME", "AERO_ENGINE", "BOMB_RACK"]
	for i in want.size():
		t.check(int(AD.Arm[want[i]]) == 28 + i and int(ArmsS.Arms[want[i]]) == 28 + i, "%s == %d in both enums" % [want[i], 28 + i])
	t.check(AD.Arm.SP_ARTILLERY == 27 and ArmsS.VEHICLE_FIRST == 23 and ArmsS.VEHICLE_LAST == 27, "old ids and vehicle range kept")
	for i in range(28, 35):
		t.check(not ArmsS.is_vehicle(i) and not ArmsS.is_ammo(i), "part %d is neither a vehicle nor ammo" % i)
	var a = ArmsS.new()
	t.check(a.stock.size() == 105 and a.tot.size() == 35, "stock is 35 x 3")

func test_navy_defs_tech_nodes(t) -> void:
	var ids := ["naval_yards", "shipbuilding_heavy", "radar_aa"]
	t.check(Tech.NAVY_NODES.size() == 3, "three navy/air nodes")
	var tc = Tech.new()
	var listed := {}
	for n in tc.nodes():
		t.check(not listed.has(n.id), "node %s listed once" % n.id)
		listed[n.id] = true
	var grid := {}
	for n in tc.nodes():
		var key := Vector2i(int(n.get("col", -1)), int(n.get("row", -1)))
		t.check(not grid.has(key), "%s has its own grid cell %s (also %s)" % [n.id, key, grid.get(key, "")])
		grid[key] = n.id
	for i in ids.size():
		var id: String = ids[i]
		var n: Dictionary = tc.node(id)
		t.check(not n.is_empty() and Tech.NAVY_NODES[i].id == id and listed.has(id), "%s exists and is listed" % id)
		t.check(tc.name_of(id) != id and tc.cost(id) > 0, "%s has a name and a cost" % id)
		var want: Array = [["coastal_gun"], [], ["aa_gun", "radar_post"]][i]   # N4: the coast and air defences
		t.check(Array(n.kinds) == want, "%s unlocks %s" % [id, str(want)])
		for k: String in n.kinds:
			t.check(Defs.BUILDINGS_ARMY.has(k) and String(Defs.BUILDINGS_ARMY[k].tech) == id, "%s is a BUILDINGS_ARMY row on %s" % [k, id])
		for r: String in n.req:
			t.check(not tc.node(r).is_empty(), "%s req %s exists" % [id, r])
		t.check(not tc.available(id) and not tc.unlocked(id), "%s locked on a fresh tree" % id)
	t.check(tc.node("naval_yards").req.has("boatbuilding") and tc.node("shipbuilding_heavy").req.has("seafaring")
		and tc.node("radar_aa").req.has("aviation"), "gated behind the dock, harbour and airport nodes")
	# navy-n14: part of "all" (the sandbox and /unlock_tech all open warships and warplanes too)
	var all = Tech.new()
	all.unlock_all(true)
	var txt := JSON.stringify(all.to_dict())
	for id: String in ids:
		t.check(all.unlocked(id) and txt.contains(id), "%s in unlock_all(true) and its save" % id)
	t.check(all.rule_unlocked("naval_yards") and all.rule_unlocked("destroyer") and all.rule_unlocked("air_combat"),
		"navy rules on after unlock_all")
	for id: String in ids:   # back to the rest of the modern tree: research one by hand below
		all.done.erase(id)
	# researching one: listed in the save, round-trips, sets era 2
	var era_before: int = all.era()
	for r: String in tc.node("naval_yards").req:
		all.unlock(r)
	t.check(all.available("naval_yards"), "naval yards offered once its reqs are done")
	all.unlock("naval_yards")
	t.check(all.unlocked("naval_yards") and all.rule_unlocked("naval_yards") and not all.rule_unlocked("destroyer"), "naval yards researched")
	t.check(all.era() == 2 and era_before == 2, "era 2 (unlock_all(true) already had a modern node)")
	var d: Dictionary = all.to_dict()
	t.check((d.done as Array).has("naval_yards") and not (d.done as Array).has("shipbuilding_heavy"), "save names it once researched")
	var back = Tech.new()
	back.from_dict(d)
	t.check(back.unlocked("naval_yards") and JSON.stringify(back.to_dict()) == JSON.stringify(d), "round-trips")
	var fresh = Tech.new()
	fresh.unlock("naval_yards")
	t.check(fresh.era() == 2, "naval yards alone is an era-2 node")

## navy-n5 recruits the navy rows (N1 left them out): every class past the land kinds is a NEW_IDS row trained at a
## port, and the plane rows train at airports only (navy-n3 flipped the air switch) (tests/test_navy_cmds.gd drives the real recruits).
func test_navy_defs_not_recruitable(t) -> void:
	for c in B.CLASSES.size():
		var row: Dictionary = B.CLASSES[c]
		var k := AD.kind_index(String(row.unit))
		if NEW_IDS.has(String(row.id)):
			t.check(k >= AD.KIND_COUNT_V021 and B.is_port_cls(c), "navy class %s trains at a port" % row.id)
			t.check(not B.is_air_cls(c) or B.depot_kinds(c) == ["airport"], "plane class %s trains at an airport only" % row.id)
			continue
		t.check(k >= 0 and k < AD.KIND_COUNT_V021, "class %s trains land kind %s" % [row.id, row.unit])
