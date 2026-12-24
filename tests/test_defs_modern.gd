extends RefCounted
## v0.2.1 lane L3 (army-modern 3.3 / 7.1): the seven new materials (Res 15-21), the SALTPETER / OIL deposits and
## the BUILDINGS_MODERN workshop rows. Pure defs + world-gen checks plus one colony save load.

const Defs = preload("res://sim/defs.gd")
const WorldGen = preload("res://sim/world_gen.gd")
const World = preload("res://sim/world.gd")
const Sim = preload("res://sim/sim.gd")
const Tech = preload("res://sim/tech.gd")
const ArmsS = preload("res://sim/army/arms.gd")

const OLD_IDS := ["logs", "stone", "food", "planks", "wheat", "flour", "bread", "wool", "cloth", "meat",
	"cut_stone", "coal", "iron_ore", "iron", "parts"]
const NEW_IDS := ["saltpeter", "steel", "oil", "fuel", "gunpowder", "explosive", "engine"]
const OLD_MEAL := [0, 0, 1, 0, 0, 0, 3, 0, 0, 2, 0, 0, 0, 0, 0]
const OLD_START := [45, 10, 30, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
const CW := Defs.WORLD_W / Defs.DEPOSIT_CELL

static func _node_ids() -> Dictionary:
	var ids := {}
	for n in Tech.NODES + Tech.TRANSPORT_NODES + Tech.NAVY_NODES:   # navy-n14: part rows gate on aviation / navy nodes
		ids[String(n.id)] = n
	return ids

func test_res_ids_appended(t) -> void:
	var R = Defs.Res
	t.check(Defs.RES_COUNT == 27 and Defs.RES_COUNT_V023 == 22, "RES_COUNT %d (v0.2.4 LV-B: level goods live)" % Defs.RES_COUNT)
	t.check(R.LOGS == 0 and R.CUT_STONE == 10 and R.COAL == 11 and R.IRON_ORE == 12 and R.IRON == 13 and R.PARTS == 14,
		"old Res ids moved")
	t.check(R.SALTPETER == 15 and R.STEEL == 16 and R.OIL == 17 and R.FUEL == 18 and R.GUNPOWDER == 19
		and R.EXPLOSIVE == 20 and R.ENGINE == 21, "new Res ids not 15-21")
	for tbl in [Defs.RES_NAMES, Defs.RES_IDS, Defs.MEAL_VALUE, Defs.START_STOCK]:
		t.check(tbl.size() == Defs.RES_COUNT, "per-Res table size %d" % tbl.size())
	for i in 15:
		t.check(Defs.RES_IDS[i] == OLD_IDS[i], "RES_IDS[%d] changed" % i)
		t.check(Defs.MEAL_VALUE[i] == OLD_MEAL[i] and Defs.START_STOCK[i] == OLD_START[i], "old value %d changed" % i)
	for i in 7:
		t.check(Defs.RES_IDS[15 + i] == NEW_IDS[i], "RES_IDS[%d] = %s" % [15 + i, Defs.RES_IDS[15 + i]])
		t.check(Defs.res_index(NEW_IDS[i]) == 15 + i, "res_index(%s)" % NEW_IDS[i])
		t.check(Defs.MEAL_VALUE[15 + i] == 0 and Defs.START_STOCK[15 + i] == 0, "new res %d not 0 in meal/start" % (15 + i))
		t.check(String(Defs.RES_NAMES[15 + i]) != "", "new res %d has no display name" % (15 + i))
	# deposits: appended, old values unchanged
	var D = Defs.Deposit
	t.check(D.NONE == 0 and D.IRON == 1 and D.COAL == 2 and D.SALTPETER == 3 and D.OIL == 4, "Deposit ids")
	t.check(Defs.DEPOSIT_NAMES.size() == 5 and Defs.DEPOSIT_RES.size() == 5 and Defs.DEPOSIT_AMOUNT.size() == 5
		and Defs.DEPOSIT_AMOUNT_VAR.size() == 5, "deposit tables not 5 long")
	t.check(Defs.DEPOSIT_RES[1] == R.IRON_ORE and Defs.DEPOSIT_RES[2] == R.COAL and Defs.DEPOSIT_RES[3] == R.SALTPETER
		and Defs.DEPOSIT_RES[4] == R.OIL, "DEPOSIT_RES")
	t.check(Defs.DEPOSIT_AMOUNT[1] == 900 and Defs.DEPOSIT_AMOUNT[2] == 1100 and Defs.DEPOSIT_AMOUNT_VAR[1] == 300
		and Defs.DEPOSIT_AMOUNT_VAR[2] == 400, "old deposit amounts changed")

func test_every_cost_array_is_res_count_long(t) -> void:
	var n := 0
	for tbl in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_ARMY, Defs.BUILDINGS_MODERN]:
		for kind in tbl:
			var c: Array = tbl[kind].cost
			t.check(c.size() == Defs.RES_COUNT, "%s cost is %d long" % [kind, c.size()])
			for v in c:
				t.check(typeof(v) == TYPE_INT and int(v) >= 0, "%s cost has %s" % [kind, str(v)])
			n += 1
	t.check(n > 40, "only %d rows" % n)
	# The padding only appended zeros: stage 3 / army rows never cost a new material.
	for tbl in [Defs.BUILDINGS, Defs.BUILDINGS_S3, Defs.BUILDINGS_ARMY]:
		for kind in tbl:
			if kind in ["concrete_wall", "bunker", "mg_nest", "at_gun", "landmine", "aa_gun", "coastal_gun", "radar_post", "sky_launcher"]:
				continue   # v0.2.1 L11: the modern defence rows (Walls.COSTS_V021 pay STEEL by design)
			for r in range(15, Defs.RES_COUNT):
				t.check(int(tbl[kind].cost[r]) == 0, "%s pays new res %d" % [kind, r])
	t.check(Defs.catalog().size() > 0 and Defs.catalog_s3().size() == Defs.BUILD_ORDER_S3.size()
		and Defs.catalog_army().size() == Defs.CATALOG_ORDER_ARMY.size()
		and Defs.catalog_modern().size() == Defs.BUILD_ORDER_MODERN.size(), "catalogs")

func test_modern_rows_and_crafts(t) -> void:
	var nodes := _node_ids()
	var WANT := {   # kind: [size, power_use, workers, tech]
		"smithy": [Vector2i(2, 2), 0, 2, "armoury"], "saltpeter_works": [Vector2i(2, 2), 0, 2, "saltpeter"],
		"nitre_bed": [Vector2i(2, 2), 0, 2, "saltpeter"], "powder_mill": [Vector2i(2, 2), 0, 2, "gunpowder"],
		"arsenal": [Vector2i(3, 3), 4, 3, "firearms"], "steel_mill": [Vector2i(3, 3), 10, 3, "steelmaking"],
		"oil_pump": [Vector2i(2, 2), 4, 1, "oil"], "refinery": [Vector2i(3, 3), 8, 2, "oil"],
		"engine_works": [Vector2i(3, 3), 10, 3, "combustion"], "arms_factory": [Vector2i(4, 3), 12, 4, "automatic_weapons"],
		"vehicle_factory": [Vector2i(4, 4), 20, 4, "motor_vehicles"], "vehicle_depot": [Vector2i(3, 4), 6, 2, "motor_vehicles"],
	}
	t.check(Defs.BUILD_ORDER_MODERN.size() == WANT.size() and Defs.BUILDINGS_MODERN.size() == WANT.size(), "row count")
	for kind in Defs.BUILD_ORDER_MODERN:
		t.check(WANT.has(kind) and Defs.has_kind(kind) and Defs.is_modern_kind(kind), "%s missing" % kind)
		if not WANT.has(kind):
			continue
		var d: Dictionary = Defs.bdef(kind)
		var w: Array = WANT[kind]
		t.check(d.size == w[0] and int(d.power_use) == w[1] and int(d.cap) == w[2] and d.tech == w[3],
			"%s size/power/workers/tech %s %d %d %s" % [kind, d.size, d.power_use, d.cap, d.tech])
		t.check(nodes.has(d.tech) and (nodes[d.tech].kinds as Array).has(kind), "%s: tech node %s does not list it" % [kind, d.tech])
		t.check(d.owner == ("public" if kind == "vehicle_depot" else "dual"), "%s owner %s" % [kind, d.owner])
		t.check(typeof(d.flag) == TYPE_BOOL and typeof(d.arms_shop) == TYPE_BOOL, "%s flag fields" % kind)
		if d.arms_shop:
			t.check(d.flag, "arms workshop %s has no flag pole" % kind)
		t.check(not Defs.is_s3_kind(kind) and not Defs.is_army_piece(kind), "%s leaks into S3 / army pieces" % kind)
		t.check(int(d.build) > 0 and String(d.cat) != "" and String(d.desc) != "", "%s build/cat/desc" % kind)
		t.check(typeof(d.crafts) == TYPE_ARRAY, "%s crafts" % kind)
		for row in d.crafts:
			var keys: Array = row.keys()
			for k in ["out", "arms", "n", "in", "ticks", "tech"]:
				t.check(keys.has(k), "%s recipe lacks %s" % [kind, k])
			t.check(typeof(row.out) == TYPE_INT and typeof(row.arms) == TYPE_BOOL and typeof(row.n) == TYPE_INT
				and typeof(row.ticks) == TYPE_INT and typeof(row.tech) == TYPE_STRING, "%s recipe types" % kind)
			if row.arms:
				t.check(int(row.out) >= 0 and int(row.out) < ArmsS.ARMS_COUNT and ArmsS.ARMS_COUNT == 35, "%s arms out %d" % [kind, row.out])
			else:
				t.check(int(row.out) >= 0 and int(row.out) < Defs.RES_COUNT, "%s res out %d" % [kind, row.out])
			t.check(int(row.n) > 0 and int(row.ticks) > 0, "%s n/ticks" % kind)
			t.check(row.tech == "" or nodes.has(row.tech), "%s recipe tech %s is not a node" % [kind, row.tech])
			for pair in row["in"]:
				t.check(pair.size() == 2 and int(pair[0]) >= 0 and int(pair[0]) < Defs.RES_COUNT and int(pair[1]) > 0,
					"%s input %s" % [kind, str(pair)])
			for pair in row.get("arms_in", []):
				t.check(pair.size() == 2 and int(pair[0]) >= 0 and int(pair[0]) < ArmsS.ARMS_COUNT and int(pair[1]) > 0,
					"%s arms input %s" % [kind, str(pair)])
		if d.has("craft"):   # legacy recipe = crafts[0]
			var c0: Dictionary = d.crafts[0]
			t.check(int(d.craft.out_n) == int(c0.n) and int(d.craft.ticks) == int(c0.ticks) and d.craft.ins == c0["in"],
				"%s craft != crafts[0]" % kind)
	# spot checks against the plan's table (7.1)
	var A = ArmsS.Arms
	var sm: Array = Defs.bdef("smithy").crafts
	t.check(sm.size() == 7 and sm[0].out == A.SPEAR and sm[5].out == A.CROSSBOW and sm[5].tech == "crossbows"
		and sm[6].out == A.ARROWS and sm[6].n == 20, "smithy recipes")
	var vf: Array = Defs.bdef("vehicle_factory").crafts
	t.check(vf.size() == 10 and vf[3].out == A.HEAVY_TANK and vf[3].tech == "heavy_armour"
		and vf[4].out == A.SP_ARTILLERY and vf[4].arms_in == [[A.ARTILLERY_GUN, 1]], "vehicle factory recipes")
	var pm: Array = Defs.bdef("powder_mill").crafts
	t.check(pm[0].out == Defs.Res.GUNPOWDER and pm[0].n == 2 and pm[1].out == Defs.Res.EXPLOSIVE and pm[1].tech == "explosives", "powder mill")
	t.check(Defs.bdef("saltpeter_works").dep_kind == Defs.Deposit.SALTPETER and Defs.bdef("oil_pump").dep_kind == Defs.Deposit.OIL,
		"dep_kind")
	t.check(Defs.bdef("vehicle_depot").crafts.is_empty(), "the depot makes nothing")
	t.check(Defs.burns("nitre_bed") and not Defs.burns("steel_mill"), "burns")
	# crafts_of falls back to the legacy craft
	var sme: Array = Defs.crafts_of("smelter")
	t.check(sme.size() == 1 and sme[0].out == Defs.Res.IRON and not sme[0].arms, "crafts_of(smelter)")
	t.check(Defs.crafts_of("no_such_kind").is_empty() and Defs.crafts_of("house").is_empty(), "crafts_of misc")

func test_v020_colony_with_15_long_stocks_loads_padded(t) -> void:
	var s = Sim.new()
	s.new_game(1)
	s.step()
	var c = s.colony
	c.stock[Defs.Res.IRON] = 7
	var d: Dictionary = JSON.parse_string(JSON.stringify(c.to_dict()))
	var cut := 0
	for k in ["stock", "stock_reserved", "produced"]:
		if d.has(k) and d[k] is Array and d[k].size() == Defs.RES_COUNT:
			d[k].resize(15)
			cut += 1
	for b in d.get("buildings", []):
		for f in ["delivered", "incoming", "out", "out_res", "inp", "inp_inc"]:
			if b.has(f) and b[f] is Array and b[f].size() == Defs.RES_COUNT:
				b[f].resize(15)
	t.check(cut == 3, "the save had %d per-Res arrays to cut" % cut)
	var c2 = _fresh_colony()
	c2.from_dict(d)
	t.check(c2.stock.size() == Defs.RES_COUNT and c2.stock_reserved.size() == Defs.RES_COUNT and c2.produced.size() == Defs.RES_COUNT,
		"padded sizes %d %d %d" % [c2.stock.size(), c2.stock_reserved.size(), c2.produced.size()])
	t.check(int(c2.stock[Defs.Res.IRON]) == 7 and int(c2.stock[Defs.Res.ENGINE]) == 0, "values after the pad")
	for b in c2.buildings:
		for f in ["delivered", "incoming", "out", "out_res", "inp", "inp_inc"]:
			t.check((b[f] as Array).size() == Defs.RES_COUNT, "building %s %s not padded" % [b.kind, f])
	t.check(c2.canonical() == c.canonical(), "hash differs after loading a 15-long save")

func _fresh_colony():
	var s = Sim.new()
	s.new_game(1)
	s.step()
	return s.colony

func test_deposit_post_pass_keeps_old_and_adds_new(t) -> void:
	for sd in [1, 7, 42]:
		var on = WorldGen.new(sd)
		var off = WorldGen.new(sd)
		off.modern_deposits = false
		var old_n := 0
		var counts := [0, 0, 0, 0, 0]
		for ccy in range(250, 282):
			for ccx in range(375, 407):
				var a: Dictionary = off.deposit_cell(ccx, ccy)
				var b: Dictionary = on.deposit_cell(ccx, ccy)
				if not a.is_empty():
					old_n += 1
					t.check(a == b and str(a) == str(b), "seed %d cell %d,%d: an old deposit changed" % [sd, ccx, ccy])
					t.check(a.kind == Defs.Deposit.IRON or a.kind == Defs.Deposit.COAL, "base pass made kind %d" % a.kind)
					continue
				if b.is_empty():
					continue
				counts[int(b.kind)] += 1
				t.check(b.kind == Defs.Deposit.SALTPETER or b.kind == Defs.Deposit.OIL, "post-pass kind %d" % b.kind)
				t.check(int(b.id) == ccy * CW + posmod(ccx, CW) and b.tiles.size() >= 8, "post-pass deposit shape")
				var lo: int = Defs.DEPOSIT_AMOUNT[b.kind]
				t.check(int(b.amount) >= lo and int(b.amount) <= lo + int(Defs.DEPOSIT_AMOUNT_VAR[b.kind]), "amount %d" % b.amount)
				var x0 := posmod(ccx, CW) * Defs.DEPOSIT_CELL
				var y0 := ccy * Defs.DEPOSIT_CELL
				for p in b.tiles:
					t.check(p.x >= x0 and p.x < x0 + Defs.DEPOSIT_CELL and p.y >= y0 and p.y < y0 + Defs.DEPOSIT_CELL, "tile outside cell")
		t.check(old_n > 10, "seed %d: only %d iron/coal deposits" % [sd, old_n])
		t.check(counts[3] > 0 and counts[4] > 0, "seed %d: saltpeter %d oil %d" % [sd, counts[3], counts[4]])
	# Through World (the cached layer) the new kinds are visible and pure: two worlds agree.
	var w1 = World.new(7)
	var w2 = World.new(7)
	var list: Array = w1.deposits_in_rect(6000, 4000, 512, 512)
	var seen := 0
	for d in list:
		if d.kind == Defs.Deposit.SALTPETER or d.kind == Defs.Deposit.OIL:
			seen += 1
			var p: Vector2i = d.tiles[0]
			t.check(w1.deposit_at(p.x, p.y) == d.kind and w2.deposit_id_at(p.x, p.y) == d.id and w2.deposit(d.id) == d, "lookup")
	t.check(seen > 0, "no saltpeter / oil through World")
