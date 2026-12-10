extends RefCounted
## Army vehicles, sim side (v0.2.1 lane L7; army-modern.md 7.2 / 9.2): fuel burn and the empty-tank stop, wheeled
## vs tracked terrain (speed and refusals), the per-squad path queue, repair by F_REPAIR rows (with and without
## parts), wrecks and bail-out records, save round-trip, pre-v0.2.1 save load, foot-only hashes unchanged and two
## runs hashing the same. (tests/test_army_vehicles.gd is the art lane's recipe test.)

const Defs = preload("res://sim/defs.gd")
const World = preload("res://sim/world.gd")
const Army = preload("res://sim/army/army.gd")
const AD = preload("res://sim/army/army_defs.gd")
const Vehicles = preload("res://sim/army/vehicles.gd")

const BX := 1200
const BY := 5200
const P := AD.Faction.PLAYER

static func _paint(w, ox: int, oy: int, r: int, t: int = Defs.Terrain.GRASS) -> void:
	for yy in range(-r, r + 1):
		for xx in range(-r, r + 1):
			w.set_tile(posmod(ox + xx, Defs.WORLD_W), oy + yy, t)

static func _arena(w = null):
	if w == null:
		w = World.new(77)
		_paint(w, BX, BY, 30)
	var a = Army.new()
	a.attach_world(w)
	a.lod_force = AD.Lod.HOT
	return a

static func _put(a, kind: String, fac: int, tx: int, ty: int, sq: int = -1) -> int:
	return a.spawn(kind, fac, tx * AD.SUB + AD.SUB / 2, ty * AD.SUB + AD.SUB / 2, sq)

static func _json(d: Dictionary) -> Dictionary:
	return JSON.parse_string(JSON.stringify(d))

## A forest wall at x = BX + 4 (y BY-30..BY+30) with one gap at y = BY + 6; a wheeled squad west of it ordered east.
static func _wall_world():
	var w = World.new(77)
	_paint(w, BX, BY, 30)
	for yy in range(-30, 31):
		if yy != 6:
			w.set_tile(BX + 4, BY + yy, Defs.Terrain.FOREST)
	return w

static func _wall_run(ticks: int):
	var a = _arena(_wall_world())
	var sq: int = a.squads.create(P)
	var u := _put(a, "armored_car", P, BX, BY, sq)
	_put(a, "engineer", P, BX - 1, BY)
	a.hp[u] -= 40 * AD.MILLI
	a.set_order(sq, AD.Op.MOVE, BX + 10, BY)
	for i in ticks:
		a.tick(null)
	return a

# --- Fuel ------------------------------------------------------------------------------------------------

func test_vehicle_fields_at_spawn(t) -> void:
	var a = _arena()
	var tank := _put(a, "light_tank", P, BX, BY)
	var car := _put(a, "armored_car", P, BX, BY + 2)
	var man := _put(a, "rifleman", P, BX, BY + 4)
	t.check(a.fuel[tank] == 500 and a.fuelmax[tank] == 500 and a.mover[tank] == AD.Mover.TRACKED and a.crew[tank] == 3,
		"light tank: full tank 500, tracked, crew 3 (got %d/%d m%d c%d)" % [a.fuel[tank], a.fuelmax[tank], a.mover[tank], a.crew[tank]])
	t.check(a.fuel[car] == 400 and a.mover[car] == AD.Mover.WHEELED and a.crew[car] == 2, "armored car: 400, wheeled, crew 2")
	t.check(a.fuel[man] == 0 and a.fuelmax[man] == 0 and a.mover[man] == 0 and a.vwp[man] == 0, "a foot row has no vehicle state")

func test_fuel_burns_per_tile_and_empty_tank_stops(t) -> void:
	var a = _arena()
	var car := _put(a, "armored_car", P, BX, BY)
	for i in 400:
		if a._step(car, (BX + 10) * AD.SUB + 128, BY * AD.SUB + 128, 1):
			break
	t.check(a.x[car] >> 8 == BX + 10, "the car drove 10 tiles")
	t.check(a.fuel[car] == 390, "wheeled: 1 fuel a tile (400 -> %d)" % a.fuel[car])
	var tank := _put(a, "light_tank", P, BX, BY + 3)
	a.fuel[tank] = 5
	for i in 600:
		a._step(tank, (BX + 20) * AD.SUB + 128, (BY + 3) * AD.SUB + 128, 1)
	t.check(a.fuel[tank] == 0, "tracked: 2 a tile, clamped at 0 (got %d)" % a.fuel[tank])
	t.check(a.x[tank] >> 8 == BX + 3, "an empty tank stops after the tile that drained it (at %d)" % ((a.x[tank] >> 8) - BX))
	var x0: int = a.x[tank]
	var moved: bool = a._step(tank, (BX + 20) * AD.SUB, (BY + 3) * AD.SUB, 1)
	t.check(not moved and a.x[tank] == x0 and a.stuck[tank] == 0, "empty: no move, not counted as stuck")
	t.check(a.state[tank] != AD.St.FREE, "an empty vehicle stays on the field (it still fights)")
	# foot rows never burn and never take the vehicle walk
	var man := _put(a, "rifleman", P, BX, BY + 6)
	for i in 100:
		a._step(man, (BX + 5) * AD.SUB + 128, (BY + 6) * AD.SUB + 128, 1)
	t.check(a.fuel[man] == 0 and a.x[man] >> 8 == BX + 5, "a foot soldier walks as before")

# --- Mover profiles --------------------------------------------------------------------------------------

func test_wheeled_vs_tracked_terrain(t) -> void:
	var w = World.new(77)
	_paint(w, BX, BY, 30)
	for yy in range(-30, 31):
		for xx in range(4, 9):
			w.set_tile(BX + xx, BY + yy, Defs.Terrain.FOREST)
	var a = _arena(w)
	var car := _put(a, "armored_car", P, BX, BY)
	var tank := _put(a, "light_tank", P, BX, BY + 4)
	for i in 300:
		a._step(car, (BX + 12) * AD.SUB + 128, BY * AD.SUB + 128, 1)
		a._step(tank, (BX + 12) * AD.SUB + 128, (BY + 4) * AD.SUB + 128, 1)
	t.check(a.x[car] >> 8 == BX + 3, "wheeled stops at the forest edge (at %d)" % ((a.x[car] >> 8) - BX))
	t.check(a.x[tank] >> 8 == BX + 12, "tracked crosses the forest")
	# speeds: tracked in forest x0.5, wheeled on a road x1.5, both x1 on grass
	var tk2 := _put(a, "light_tank", P, BX + 6, BY + 10)
	var sx: int = a.x[tk2]
	a._step(tk2, (BX + 7) * AD.SUB + 250, (BY + 10) * AD.SUB + 128, 1)
	t.check(a.x[tk2] - sx == a.spe[tk2] * 50 / 100, "tracked in forest: half speed (%d vs spe %d)" % [a.x[tk2] - sx, a.spe[tk2]])
	var c2 := _put(a, "armored_car", P, BX - 10, BY + 12)
	sx = a.x[c2]
	a._step(c2, (BX - 2) * AD.SUB, (BY + 12) * AD.SUB + 128, 1)
	t.check(a.x[c2] - sx == a.spe[c2], "wheeled on grass: full speed")
	a.veh.arena_roads[a.tk[c2]] = 1
	sx = a.x[c2]
	a._step(c2, (BX - 2) * AD.SUB, (BY + 12) * AD.SUB + 128, 1)
	t.check(a.x[c2] - sx == a.spe[c2] * 150 / 100, "wheeled on a road: x1.5 (%d vs spe %d)" % [a.x[c2] - sx, a.spe[c2]])
	t.check(Vehicles.may_enter(AD.Mover.WHEELED, Defs.Terrain.BOULDER) == false and Vehicles.may_enter(AD.Mover.TRACKED, Defs.Terrain.BOULDER),
		"rough ground (boulders) refuses wheeled only")

func test_path_queue_finds_the_gap(t) -> void:
	var a = _wall_run(420)
	var car := -1
	for u in a.n:
		if a.state[u] != AD.St.FREE and a.mover[u] == AD.Mover.WHEELED:
			car = u
	t.check(car >= 0, "the car lives")
	t.check(a.x[car] >> 8 > BX + 4, "the wheeled car got past the forest wall through its gap (at x %d, y %d)" % [(a.x[car] >> 8) - BX, (a.y[car] >> 8) - BY])
	t.check(a.veh.paths.size() >= 1, "a path was searched and kept for the squad")
	t.check(a.veh.queue.is_empty(), "no search left waiting")

# --- Repair, wrecks, bail-out ---------------------------------------------------------------------------

func test_repair_restores_hp(t) -> void:
	var a = _arena()
	var tank := _put(a, "light_tank", P, BX, BY)
	var eng := _put(a, "engineer", P, BX + 1, BY)
	var far_tank := _put(a, "light_tank", P, BX + 12, BY)
	a.hp[tank] = a.hpmax[tank] - 50 * AD.MILLI
	a.hp[far_tank] = a.hpmax[far_tank] - 50 * AD.MILLI
	for i in AD.TPS + 1:      # repairs at ticks 0 and 30
		a.tick(null)
	t.check(a.hp[tank] == a.hpmax[tank] - 30 * AD.MILLI, "10 hp a second per mechanic (hp %d)" % [(a.hpmax[tank] - a.hp[tank]) / AD.MILLI])
	t.check(a.hp[far_tank] == a.hpmax[far_tank] - 50 * AD.MILLI, "out of reach: no repair")
	for i in AD.TPS * 4:
		a.tick(null)
	t.check(a.hp[tank] == a.hpmax[tank], "capped at full hp")
	# with a parts hook: 1 PARTS buys 100 hp; none in stock = no repair
	var b = _arena()
	var bt := _put(b, "light_tank", P, BX, BY)
	_put(b, "engineer", P, BX + 1, BY)
	b.hp[bt] = b.hpmax[bt] - 300 * AD.MILLI
	var stock := {"n": 1, "taken": 0}
	b.veh.parts_take = func(_f: int, n: int) -> int:
		var k: int = mini(n, int(stock["n"]))
		stock["n"] = int(stock["n"]) - k
		stock["taken"] = int(stock["taken"]) + k
		return k
	for i in AD.TPS * 15 + 1:
		b.tick(null)
	t.check(int(stock["taken"]) == 1 and b.hp[bt] == b.hpmax[bt] - 200 * AD.MILLI,
		"one PARTS mended exactly 100 hp, then repair stops (taken %d, missing %d hp)" % [int(stock["taken"]), (b.hpmax[bt] - b.hp[bt]) / AD.MILLI])

func test_wreck_and_bailout_record(t) -> void:
	var a = _arena()
	var sq: int = a.squads.create(P)
	var tank := _put(a, "light_tank", P, BX + 2, BY + 3, sq)
	_put(a, "light_tank", P, BX + 2, BY + 5, sq)
	var px: int = a.x[tank]
	var py: int = a.y[tank]
	var ki: int = a.kind[tank]
	a._die(tank, -1, "test")
	t.check(a.veh.wreck_n() == 1, "a dead vehicle leaves a wreck")
	var wr: PackedInt32Array = a.veh.wrecks
	t.check(wr[1] == BX + 2 and wr[2] == BY + 3 and wr[3] == ki and wr[4] == P and wr[5] == Vehicles.WRECK_HP * AD.MILLI,
		"wreck: tile, kind, faction, 2000 hp pile")
	t.check(a.veh.bail_n() == 1, "one bail-out record")
	var b: PackedInt32Array = a.veh.take_bailouts()
	t.check(b.size() == Vehicles.BAIL_W and b[1] == P and b[2] == sq and b[3] == ki and b[4] == px and b[5] == py and b[6] == 3 and b[7] == tank,
		"record: faction, squad, kind, position, crew 3, row")
	t.check(a.veh.bail_n() == 0, "take_bailouts clears them")
	# salvage: the pile empties, the kind comes back (the caller pays 30 % of its steel)
	var id: int = wr[0]
	t.check(a.veh.salvage(id, 1000 * AD.MILLI) == -1 and a.veh.wreck_n() == 1, "half salvaged: still there")
	t.check(a.veh.salvage(id, 1000 * AD.MILLI) == ki and a.veh.wreck_n() == 0, "salvaged: gone, kind returned")
	# removed rows (discharge, hand-offs) leave nothing
	var c := _put(a, "armored_car", P, BX, BY)
	a.kill(c)
	t.check(a.veh.wreck_n() == 0 and a.veh.bail_n() == 0, "kill() (removed) leaves no wreck and no record")

# --- Save, load, hash ------------------------------------------------------------------------------------

func test_save_round_trip_mid_run(t) -> void:
	var a = _wall_run(40)
	a._die(_put(a, "heavy_tank", P, BX - 5, BY - 5), -1, "test")
	var b = _arena(_wall_world())
	b.from_dict(_json(a.to_dict()))
	t.check(b.canonical() == a.canonical(), "same hash right after load")
	t.check(a.to_dict().has("veh"), "vehicle state is saved")
	for i in 300:
		a.tick(null)
		b.tick(null)
	t.check(b.canonical() == a.canonical(), "same hash 300 ticks after load")

func test_old_save_loads_with_defaults(t) -> void:
	var a = _arena()
	var tank := _put(a, "light_tank", P, BX, BY)
	var man := _put(a, "rifleman", P, BX + 2, BY)
	var d: Dictionary = _json(a.to_dict())
	# strip the v0.2.1 columns, as a v0.2.0 save has them
	var rows: Dictionary = d["rows"]
	var names: Array = rows["f"]
	rows["f"] = names.slice(0, 58)
	var nr := []
	for r in rows["rows"]:
		nr.append((r as Array).slice(0, 59))
	rows["rows"] = nr
	d.erase("veh")
	var b = _arena()
	b.from_dict(d)
	t.check(b.fuel[tank] == 500 and b.fuelmax[tank] == 500 and b.mover[tank] == AD.Mover.TRACKED and b.crew[tank] == 3,
		"a v0.2.0 tank loads with a full tank and its profile")
	t.check(b.fuel[man] == 0 and b.mover[man] == 0 and b.crew[man] == 0, "a v0.2.0 foot row loads all 0")
	t.check(b.canonical() == a.canonical(), "and hashes as a fresh army of the same rows")

func test_foot_only_hash_has_no_vehicle_sections(t) -> void:
	var a = _arena()
	for i in 6:
		_put(a, "rifleman", P, BX + i, BY)
	for i in 20:
		a.tick(null)
	var rc: PackedInt32Array = a.rows_canonical()
	t.check(rc.size() == 1 + a.live * (1 + 58), "foot rows hash only the v0.2.0 fields (size %d)" % rc.size())
	t.check(a.veh.is_empty() and a.veh.canonical().is_empty() and not a.to_dict().has("veh"), "no vehicle section saved or hashed")

func test_two_runs_same_hash(t) -> void:
	var a = _wall_run(300)
	var b = _wall_run(300)
	t.check(a.canonical() == b.canonical(), "two runs, same hash")
	t.check(a.canonical().size() > 0 and not a.veh.is_empty(), "the runs had vehicle state to compare")
