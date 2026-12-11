extends RefCounted
## v0.2.1 lane L8 supply tests (sim/army/supply.gd, army-modern 3.5 / 8.1): the registry's src column and the
## modern rows (FUEL + ARROWS..ROCKETS), lazy definition (an era 0 supply hashes as before), the priority order, the
## kit-to-ammo map, squad fitting on leaving home, kit-row and fuel top-ups, the stock hook (free while unset), the
## colony stock helpers and the vehicles parts_take hook, and a save round trip with modern rows.

const AD = preload("res://sim/army/army_defs.gd")
const Defs = preload("res://sim/defs.gd")
const Supply = preload("res://sim/army/supply.gd")
const Squads = preload("res://sim/army/squads.gd")
const Arms = preload("res://sim/army/arms.gd")

const DAY := Defs.DAY_TICKS

class FakeArmy:
	var squads
	var kind := PackedInt32Array()
	var ammo := PackedInt32Array()
	var ammomax := PackedInt32Array()
	var fuel := PackedInt32Array()
	var fuelmax := PackedInt32Array()

	func add(k: String, ammo_now: int, fuel_now: int) -> int:
		var ki := AD.kind_index(k)
		var row: Dictionary = AD.UNITS[ki]
		kind.append(ki)
		ammomax.append(int(row.ammo)); ammo.append(ammo_now)
		var fm := int(row.fuelmax) if (int(row.flags) & AD.F_VEHICLE) != 0 else 0
		fuelmax.append(fm); fuel.append(mini(fuel_now, fm))
		return kind.size() - 1

class FakeColony:
	var stock := {}
	var arms
	func withdraw(r: int, n: int) -> int:
		var got := mini(n, int(stock.get(r, 0)))
		stock[r] = int(stock.get(r, 0)) - got
		return got

class FakePlayer:
	var colony

class FakeSim:
	var players := []
	func player(pid: int):
		return players[pid] if pid >= 0 and pid < players.size() else null

static func _sim_with_colony() -> FakeSim:
	var s := FakeSim.new()
	var p := FakePlayer.new()
	p.colony = FakeColony.new()
	p.colony.arms = Arms.new()
	s.players.append(p)
	return s

# --- Registry -----------------------------------------------------------------------------------------------

func test_army_supply_modern_registry_lazy(t) -> void:
	var s = Supply.new()
	t.check(s.R == 2 and s.res_ids[0] == "food" and s.res_ids[1] == "ammo", "fresh supply: only the v0.2.0 rows")
	t.check(s.res_src[0] == Defs.Res.FOOD and s.res_src[1] == Supply.SRC_NONE, "food src = colony FOOD; ammo = free")
	t.check(Supply.src_of("fuel") == Defs.Res.FUEL, "fuel src = colony FUEL")
	t.check(Supply.src_of("shot") == Supply.SRC_ARMS + AD.Arm.SHOT and Supply.src_is_arms(Supply.src_of("rockets")), "ammo rows src = armoury")
	t.check(Supply.src_of("bogus") == Supply.SRC_NONE, "unknown id: free")
	var r := s.ensure_res("shells")
	t.check(r == 2 and s.R == 3 and s.res_per[r] == 1 and s.res_burn[r] == 0 and s.res_vital[r] == 0, "ensure_res defines with REG defaults")
	t.check(s.ensure_res("shells") == r and s.R == 3, "ensure_res is idempotent")
	t.check(s.ensure_res("bogus") == -1 and s.R == 3, "ensure_res ignores ids not in REG")
	var rf := s.ensure_res("fuel")
	t.check(s.res_per[rf] == Supply.FUEL_PER_GOOD, "fuel: 100 points per FUEL good")
	# an era 0 supply: identical hash whether or not the modern rows exist in REG (no row defined = no hash change)
	var a = Supply.new()
	var b = Supply.new()
	a.add_squad(0, 0); b.add_squad(0, 0)
	a.set_home(0, false, 5); b.set_home(0, false, 5)
	t.check(a.canonical() == b.canonical() and a.R == 2, "unfitted supply hashes the same (no lazy row)")

func test_army_supply_modern_priority_order(t) -> void:
	var s = Supply.new()
	s.ensure_res("shot"); s.ensure_res("fuel"); s.ensure_res("arrows")
	var o: PackedInt32Array = s.prio_order()
	t.check(o.size() == s.R, "prio order covers every row")
	t.check(s.res_ids[o[0]] == "food", "food first (vital)")
	var ids := []
	for r in o:
		ids.append(s.res_ids[r])
	t.check(ids == ["food", "ammo", "arrows", "fuel", "shot"], "then the field rows by id: %s" % [ids])
	t.check(Supply.PRIO_FOOD < Supply.PRIO_FIELD and Supply.PRIO_FIELD < Supply.PRIO_TURRET and Supply.PRIO_TURRET < Supply.PRIO_ARMS_ORDER, "food < field < turrets < arms orders")

# --- Kit-to-ammo ----------------------------------------------------------------------------------------------

func test_army_supply_modern_kit_ammo(t) -> void:
	var want := {"archer": AD.Arm.ARROWS, "crossbowman": AD.Arm.ARROWS, "rifleman": AD.Arm.SHOT, "rifler": AD.Arm.SHOT,
		"dragoon": AD.Arm.SHOT, "cannon": AD.Arm.SHELLS, "mortar": AD.Arm.SHELLS, "trooper": AD.Arm.CARTRIDGES,
		"machine_gunner": AD.Arm.CARTRIDGES, "sniper": AD.Arm.CARTRIDGES, "rocket_soldier": AD.Arm.ROCKETS,
		"artillery": AD.Arm.SHELLS, "armored_car": AD.Arm.CARTRIDGES, "apc": AD.Arm.CARTRIDGES,
		"light_tank": AD.Arm.SHELLS, "heavy_tank": AD.Arm.SHELLS, "sp_artillery": AD.Arm.SHELLS,
		"militia": -1, "guard": -1, "swordsman": -1, "axeman": -1, "grenadier": -1, "bandit_thug": -1}
	for k in ["archer", "crossbowman", "rifleman", "rifler", "dragoon", "cannon", "mortar", "trooper", "machine_gunner",
			"sniper", "rocket_soldier", "artillery", "armored_car", "apc", "light_tank", "heavy_tank", "sp_artillery",
			"militia", "guard", "swordsman", "axeman", "grenadier", "bandit_thug"]:
		var ki := AD.kind_index(k)
		t.check(ki >= 0 and Supply.kind_ammo(ki) == int(want[k]), "%s draws %d" % [k, int(want[k])])
	t.check(Supply.kit_ammo([AD.Arm.RIFLE]) == AD.Arm.SHOT and Supply.kit_ammo([AD.Arm.HEAVY_TANK]) == AD.Arm.SHELLS, "weapon fallback")
	t.check(Supply.kit_ammo([AD.Arm.SPEAR, AD.Arm.SHIELD]) == -1 and Supply.kit_ammo([]) == -1, "melee kits draw nothing")
	t.check(Supply.ammo_row(AD.Arm.CARTRIDGES) == "cartridges" and Supply.ammo_row(AD.Arm.RIFLE) == "", "ammo_row ids")
	# every unit row whose kit uses ammo maps to a REG row
	for ki in AD.UNITS.size():
		var a := Supply.kind_ammo(ki)
		if a >= 0:
			t.check(Supply.reg_index(Supply.ammo_row(a)) >= 0, "%s ammo row is registered" % AD.UNITS[ki].id)

# --- Fitting + top-ups --------------------------------------------------------------------------------------

func _modern_squad(fa: FakeArmy, s) -> int:
	var sq: int = fa.squads.create(AD.Faction.PLAYER)
	var r1 := fa.add("rifler", 0, 0)
	var r2 := fa.add("rifler", 0, 0)
	var tk := fa.add("light_tank", 0, 0)
	fa.squads.members[sq] = PackedInt32Array([r1, r2, tk])
	s.attach_army(fa)
	s.add_squad(sq, 0)
	return sq

func test_army_supply_modern_fit_and_top_up(t) -> void:
	var fa := FakeArmy.new()
	fa.squads = Squads.new()
	var s = Supply.new()
	var sq := _modern_squad(fa, s)
	var shot := 2 * fa.ammomax[0]
	var shells := fa.ammomax[2]
	var tank := fa.fuelmax[2]
	t.check(shot > 0 and shells > 0 and tank > 0, "fixture: riflers + a tank carry ammo and fuel")
	t.check(s.R == 2, "fitting waits for leaving home")
	s.set_home(sq, false, 10)
	t.check(s.cap_of(sq, "shot") == shot and s.amount(sq, "shot", 10) == shot, "shot reserve = one reload per rifler")
	t.check(s.cap_of(sq, "shells") == shells and s.cap_of(sq, "fuel") == tank, "shells + one tank of fuel")
	t.check(s.cap_of(sq, "ammo") == Supply.SQUAD_AMMO_CAP and s.cap_of(sq, "food") == Supply.SQUAD_FOOD_CAP, "v0.2.0 rows kept")
	t.check(s.unit_row_id(sq, fa.kind[0]) == "shot" and s.unit_row_id(sq, fa.kind[2]) == "shells", "members draw their kit row")
	# away: members top up from their own rows; the tank refuels from the squad's fuel
	var given: int = s.top_up_units(fa, sq, 20)
	t.check(given == shot + shells, "away: every member reloaded from its kit row (%d)" % given)
	t.check(s.amount(sq, "shot", 20) == 0 and s.amount(sq, "shells", 20) == 0 and s.amount(sq, "ammo", 20) == Supply.SQUAD_AMMO_CAP, "kit rows spent, generic ammo untouched")
	t.check(fa.fuel[2] == tank and s.amount(sq, "fuel", 20) == 0, "the tank refuelled from the squad's fuel")
	fa.ammo[0] = 0
	fa.fuel[2] = 0
	t.check(s.top_up_units(fa, sq, 21) == 0 and fa.fuel[2] == 0, "empty rows give nothing (no fallthrough to ammo)")
	# home: free refills (no stock hook)
	s.set_home(sq, true, 30)
	t.check(s.amount(sq, "shot", 30) == shot and s.amount(sq, "fuel", 30) == tank, "home refills every row (free)")
	t.check(s.top_up_units(fa, sq, 31) == fa.ammomax[0] and fa.fuel[2] == tank and s.amount(sq, "shot", 31) == shot, "home top-ups are free")
	# leaving again keeps what the rows hold (no second draw)
	s.set_home(sq, false, 40)
	t.check(s.amount(sq, "shot", 40) == shot, "re-fit keeps the refilled rows")

func test_army_supply_modern_era0_not_fitted(t) -> void:
	var fa := FakeArmy.new()
	fa.squads = Squads.new()
	var s = Supply.new()
	var sq: int = fa.squads.create(AD.Faction.PLAYER)
	var a1 := fa.add("archer", 0, 0)
	var a2 := fa.add("swordsman", 0, 0)
	fa.squads.members[sq] = PackedInt32Array([a1, a2])
	s.attach_army(fa)
	s.add_squad(sq, 0)
	var ref = Supply.new()
	ref.add_squad(sq, 0)
	s.set_home(sq, false, 10); ref.set_home(sq, false, 10)
	t.check(s.R == 2 and s.cap_of(sq, "arrows") == 0, "era 0 squad: no modern row defined")
	t.check(s.unit_row_id(sq, fa.kind[a1]) == "ammo", "archers keep the v0.2.0 ammo reserve")
	t.check(s.canonical() == ref.canonical(), "hash identical to an unattached supply")
	t.check(s.top_up_units(fa, sq, 20) == fa.ammomax[a1], "archer reloads from ammo")
	# a squad that turns era 0 loses its fitted rows on its next departure
	var fb := FakeArmy.new()
	fb.squads = Squads.new()
	var s2 = Supply.new()
	var sq2 := _modern_squad(fb, s2)
	s2.set_home(sq2, false, 10)
	s2.set_home(sq2, true, 20)
	fb.squads.members[sq2] = PackedInt32Array([])
	s2.set_home(sq2, false, 30)
	t.check(s2.cap_of(sq2, "shot") == 0 and s2.cap_of(sq2, "fuel") == 0, "unfitted on the next departure")

# --- Stock hook + colony helpers --------------------------------------------------------------------------------

func test_army_supply_modern_stock_hook(t) -> void:
	var fa := FakeArmy.new()
	fa.squads = Squads.new()
	var s = Supply.new()
	var sq := _modern_squad(fa, s)
	var sim := _sim_with_colony()
	var col = sim.players[0].colony
	col.arms.add(AD.Arm.SHOT, 0, 5)
	col.stock[Defs.Res.FUEL] = 1
	col.stock[Defs.Res.FOOD] = 0
	s.stock_take = Supply.stock_taker(weakref(sim))
	s.set_home(sq, false, 10)
	t.check(s.amount(sq, "shot", 10) == 5 and col.arms.count(AD.Arm.SHOT, 0) == 0, "shot fitted from the armoury (5 of %d)" % s.cap_of(sq, "shot"))
	t.check(s.amount(sq, "fuel", 10) == mini(s.cap_of(sq, "fuel"), Supply.FUEL_PER_GOOD) and int(col.stock[Defs.Res.FUEL]) == 0, "1 FUEL = 100 points")
	t.check(s.amount(sq, "shells", 10) == 0, "no shells in the armoury: an empty row")
	t.check(s.amount(sq, "food", 10) == Supply.SQUAD_FOOD_CAP, "the food ration stays free (per 0)")
	col.arms.add(AD.Arm.SHELLS, 0, 1000)
	col.stock[Defs.Res.FUEL] = 100
	s.set_home(sq, true, 20)
	t.check(s.amount(sq, "shells", 20) == s.cap_of(sq, "shells") and s.amount(sq, "fuel", 20) == s.cap_of(sq, "fuel"), "home refill draws the shortfall")
	var before: int = col.arms.count(AD.Arm.SHELLS, 0)
	fa.ammo[2] = 0
	var got: int = s.top_up_units(fa, sq, 21)
	t.check(got > 0 and col.arms.count(AD.Arm.SHELLS, 0) == before - fa.ammomax[2], "home top-up: rounds from the armoury")

func test_army_supply_modern_colony_take_and_parts(t) -> void:
	t.check(Supply.colony_take(null, 0, Defs.Res.PARTS, 3) == 3, "no sim: free")
	var sim := _sim_with_colony()
	var col = sim.players[0].colony
	col.stock[Defs.Res.PARTS] = 2
	t.check(Supply.colony_take(sim, 1, Defs.Res.PARTS, 3) == 3, "no such player: free")
	t.check(Supply.colony_take(sim, -1, Defs.Res.PARTS, 3) == 3, "bandits: free")
	var pt: Callable = Supply.parts_taker(weakref(sim))
	t.check(int(pt.call(AD.Faction.PLAYER, 1)) == 1 and int(col.stock[Defs.Res.PARTS]) == 1, "player repair takes 1 PARTS")
	t.check(int(pt.call(AD.Faction.PLAYER, 5)) == 1 and int(col.stock[Defs.Res.PARTS]) == 0, "capped by stock")
	t.check(int(pt.call(AD.Faction.PLAYER, 1)) == 0, "no parts: nothing")
	t.check(int(pt.call(AD.Faction.BANDIT, 1)) == 1, "bandit mechanics repair free")
	t.check(int(Supply.parts_taker(null).call(AD.Faction.PLAYER, 2)) == 2, "freed sim: free")
	col.arms.add(AD.Arm.ROCKETS, 0, 4)
	t.check(Supply.colony_take(sim, 0, Supply.SRC_ARMS + AD.Arm.ROCKETS, 10) == 4, "arms src: armoury grade 0")

# --- Save / hash ----------------------------------------------------------------------------------------------

func test_army_supply_modern_save_round_trip(t) -> void:
	var fa := FakeArmy.new()
	fa.squads = Squads.new()
	var s = Supply.new()
	var sq := _modern_squad(fa, s)
	s.set_home(sq, false, 10)
	s.top_up_units(fa, sq, 15)
	var d: Dictionary = JSON.parse_string(JSON.stringify(s.to_dict()))
	var s2 = Supply.from_dict(d)
	t.check(s2.canonical() == s.canonical(), "round trip: same hash")
	t.check(s2.res_src[s2.res_index("shot")] == Supply.SRC_ARMS + AD.Arm.SHOT and s2.res_per[s2.res_index("fuel")] == Supply.FUEL_PER_GOOD, "columns rebuilt from the id")
	t.check(s2.amount(sq, "fuel", 3 * DAY) == s.amount(sq, "fuel", 3 * DAY), "same amounts later")
	var o1: PackedInt32Array = s.prio_order()
	var o2: PackedInt32Array = s2.prio_order()
	var i1 := []
	var i2 := []
	for r in o1:
		i1.append(s.res_ids[r])
	for r in o2:
		i2.append(s2.res_ids[r])
	t.check(i1 == i2, "same priority order after load")
