extends RefCounted
## Lane civs (2026-12-05): other civilizations exist from day 1. Placement from the seed, growth from
## their macro life (lane civs2), site clearing + build refusal + gatherers skipping settlement land, old
## saves (placed only in unexplored land), the E-W seam, and zero work for far civs.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const World = preload("res://sim/world.gd")
const CD = preload("res://sim/civs/civ_defs.gd")
const CivGen = preload("res://sim/civs/civ_gen.gd")
const Civs = preload("res://sim/civs/civs.gd")
const T = Defs.Terrain

var _sims := {}

## One shared new game per seed (a new game costs ~0.1 s; tests that change state make their own).
func _game(seed: int):
	if not _sims.has(seed):
		var s = Sim.new()
		s.new_game(seed)
		_sims[seed] = s
	return _sims[seed]

func test_civs_same_seed_same_civs(t) -> void:
	var a = _game(77)
	var b = Sim.new()
	b.new_game(77)
	t.check(JSON.stringify(a.civs.to_save()) == JSON.stringify(b.civs.to_save()), "seed 77 placed the same civs twice")
	var n: int = a.civs.civ_ids().size()
	t.check(n >= CD.COUNT_MIN - 1 and n <= CD.COUNT_MAX, "civ count %d" % n)
	var c = _game(4242)
	t.check(JSON.stringify(a.civs.to_save()) != JSON.stringify(c.civs.to_save()), "another seed, other civs")
	# Variety: a stone-age camp, aliens, and a town beyond the player's start; unique names.
	var techs := {}
	var species := {}
	var names := {}
	for id in a.civs.civ_ids():
		var cv: Dictionary = a.civs.civ(id, 0)
		techs[cv.tech] = true
		species[cv.species] = true
		t.check(cv.name != "" and not names.has(cv.name), "civ %d has a unique name (%s)" % [id, cv.name])
		names[cv.name] = true
	t.check(techs.has(0) and (techs.has(3) or techs.has(4)), "tech tiers range from stone age to beyond the start: %s" % [techs.keys()])
	t.check(species.has("human") and species.has("alien"), "humans and aliens: %s" % [species.keys()])

## Lane civs2: growth is the civs' macro life (sim/civs/civ_life.gd). A settlement's layout follows its
## people; a saved-and-reloaded copy gives the same layouts; buildings never move as a town grows.
func test_civs_growth_follows_life_buildings_stay_put(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	a.civs.life.rain_override = 100
	var l1 := {}
	for sid in a.civs.sets:
		l1[sid] = a.civs.layout(sid)
	a.civs.advance_to(3 * 216000)                   # three good years
	var direct = Civs.new()
	direct.from_save(JSON.parse_string(JSON.stringify(a.civs.to_save())), a.seed, a.world)
	var grew := false
	for sid in a.civs.sets:
		var l2: Dictionary = a.civs.layout(sid)
		var d2: Dictionary = direct.layout(sid)
		t.check(JSON.stringify(l2) == JSON.stringify(d2), "settlement %d: layout == reloaded copy's" % sid)
		var b1: Array = l1[sid].buildings
		t.check(l2.buildings.size() >= b1.size(), "settlement %d keeps its buildings (%d -> %d)" % [sid, b1.size(), l2.buildings.size()])
		grew = grew or int(l2.pop) > int(l1[sid].pop)
		var k := 0
		for b in b1:
			if b[0] != "tower" and k < l2.buildings.size():
				t.check(JSON.stringify(b) == JSON.stringify(l2.buildings[k]), "settlement %d building %d stays put" % [sid, k])
				k += 1
	for id in a.civs.civ_ids():
		t.check(JSON.stringify(a.civs.civ(id)) == JSON.stringify(direct.civ(id)), "civ %d state == reloaded copy's" % id)
	t.check(grew, "populations grow in good years")

func test_civs_never_near_landing_and_never_overlap(t) -> void:
	for seed in [77, 4242, 9001]:
		var a = _game(seed)
		var home: Vector2i = a.colony.home
		var ids: Array = a.civs.civ_ids()
		for sid in a.civs.sets:
			var s: Dictionary = a.civs.sets[sid]
			var d := Defs.tile_dist(home, Vector2i(s.x, s.y))
			t.check(d >= CD.LANDING_CLEAR + int(s.r), "seed %d settlement %d: %d tiles from the landing (site r %d)" % [seed, sid, d, s.r])
			for sid2 in a.civs.sets:
				if sid2 <= sid:
					continue
				var o: Dictionary = a.civs.sets[sid2]
				var dx := Defs.wrap_dx(int(s.x), int(o.x))
				var dy := int(s.y) - int(o.y)
				t.check(dx * dx + dy * dy >= (int(s.r) + int(o.r)) * (int(s.r) + int(o.r)), "seed %d sites %d/%d overlap" % [seed, sid, sid2])
		for i in ids.size():
			var ta: Array = a.civs.civs[ids[i]].territory
			t.check(Defs.tile_dist(home, Vector2i(ta[0], ta[1])) >= CD.LANDING_CLEAR + int(ta[2]), "seed %d civ %d territory clear of the landing" % [seed, ids[i]])
			t.check(a.civs.territory_at(ta[0], ta[1]) == ids[i], "territory_at its own centre")
			for j in range(i + 1, ids.size()):
				var tb: Array = a.civs.civs[ids[j]].territory
				var dx := Defs.wrap_dx(int(ta[0]), int(tb[0]))
				var dy := int(ta[1]) - int(tb[1])
				t.check(dx * dx + dy * dy >= (int(ta[2]) + int(tb[2])) * (int(ta[2]) + int(tb[2])), "seed %d territories %d/%d overlap" % [seed, ids[i], ids[j]])
		t.check(a.civs.territory_at(home.x, home.y) == -1 and a.civs.owner_at(home.x, home.y) == -1, "seed %d: the landing is nobody's" % seed)

class AllGrass:
	func terrain_at(_x: int, _y: int) -> int:
		return Defs.Terrain.GRASS

## Squeezed into one narrow ring round the landing, civs still never overlap (some are left out).
func test_civs_crowded_placement_never_overlaps(t) -> void:
	var r: Dictionary = CivGen.place(77, AllGrass.new(), Vector2i(5000, 5000), {}, [], [[0, 0, 520]])
	var terr: Array = []
	for id in r.civs:
		terr.append(r.civs[id].territory)
	var bad := 0
	for i in terr.size():
		for j in range(i + 1, terr.size()):
			var dx := Defs.wrap_dx(int(terr[i][0]), int(terr[j][0]))
			var dy := int(terr[i][1]) - int(terr[j][1])
			if dx * dx + dy * dy < (int(terr[i][2]) + int(terr[j][2])) * (int(terr[i][2]) + int(terr[j][2])):
				bad += 1
	t.check(terr.size() >= 2 and bad == 0, "crowded: %d civs placed, %d overlapping territory pairs" % [terr.size(), bad])

## Footprints clear trees, bushes and boulders; building there is refused; gatherers skip it.
func test_civs_footprints_clear_and_refuse(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	var raw = World.new(77)          # the same world without civs
	var sid: int = a.civs.sets.keys()[0]
	var s: Dictionary = a.civs.sets[sid]
	var had := 0
	var left := 0
	var r: int = s.r
	for dy in range(-r + 3, r - 2):
		for dx in range(-r + 3, r - 2):
			if dx * dx + dy * dy > (r - 3) * (r - 3):
				continue
			var rt: int = raw.tile(int(s.x) + dx, int(s.y) + dy)
			var ct: int = a.world.tile(int(s.x) + dx, int(s.y) + dy)
			if rt == T.FOREST or rt == T.BUSH or rt == T.BOULDER:
				had += 1
				if ct != T.GRASS:
					left += 1
	t.check(had > 0 and left == 0, "site %d: %d trees/bushes/boulders before, %d left after clearing" % [sid, had, left])
	t.check(a.world.gen.terrain_at(int(s.x), int(s.y)) == a.world.tile(int(s.x), int(s.y)), "terrain_at agrees with the chunk")
	# Far from the sites nothing changed.
	var same := true
	for i in 200:
		var x: int = a.colony.home.x + (i % 20) - 10
		var y: int = a.colony.home.y + i / 20 - 5
		same = same and raw.tile(x, y) == a.world.tile(x, y)
	t.check(same, "terrain round the landing is untouched")
	# Move the colony next to the site (test only) and try to build on its land.
	var cname: String = a.civs.civ_name(int(s.civ))
	a.colony.home = Vector2i(posmod(int(s.x) + r + 20, Defs.WORLD_W), int(s.y))
	var e: String = a.colony.placement_error("storage", int(s.x) + 4, int(s.y) + 4)
	t.check(e == "belongs to %s" % cname, "building inside %s's land: '%s'" % [cname, e])
	t.check(a.civs.owner_at(int(s.x), int(s.y)) == int(s.civ), "owner_at the site centre")
	t.check(a.civs.owner_at(int(s.x) + r + 2, int(s.y)) == -1, "owner_at just outside the site")
	# Gatherers: a woodcutter-like scan from inside the site finds no grass inside it.
	var b := {"x": int(s.x), "y": int(s.y), "w": 2, "h": 2, "kind": "woodcutter", "skip": []}
	var tk: int = a.colony._find_gather(b, [T.GRASS], r + 6)
	var p := Defs.key_tile(tk) if tk >= 0 else Vector2i(-1, -1)
	t.check(tk < 0 or a.civs.owner_at(p.x, p.y) < 0, "gather target %s is outside the settlement" % [p])

## Old saves (no "civs" key) get civs only in land the player has not explored.
func test_civs_old_save_avoids_explored_land(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	var d: Dictionary = JSON.parse_string(JSON.stringify(a.to_dict()))
	d.erase("civs")
	# Pretend the player explored a wide band round the landing and walked far east.
	var home: Vector2i = a.colony.home
	var ex: Array = []
	var cx0 := home.x / Defs.CHUNK_SIZE
	var cy0 := home.y / Defs.CHUNK_SIZE
	for dy in range(-40, 41):
		for dx in range(-40, 41):
			ex.append(World.chunk_key(cx0 + dx, cy0 + dy))
	d["explored"] = ex
	var b = Sim.new()
	b.from_dict(d)
	t.check(b.civs.placed == "old_save" and b.civs.civ_ids().size() >= 3, "old save got %d civs" % b.civs.civ_ids().size())
	var bad := 0
	for sid in b.civs.sets:
		var s: Dictionary = b.civs.sets[sid]
		var r: int = s.r
		for yy in [int(s.y) - r, int(s.y), int(s.y) + r]:
			for xx in [int(s.x) - r, int(s.x), int(s.x) + r]:
				if b.explored.has(World.chunk_key(floori(float(xx) / Defs.CHUNK_SIZE), floori(float(yy) / Defs.CHUNK_SIZE))):
					bad += 1
		for pt: Vector2i in [b.colony.home, b.hero_tile()]:
			var dx := Defs.wrap_dx(int(s.x), pt.x)
			var dy := int(s.y) - pt.y
			if dx * dx + dy * dy < (CD.OLD_SAVE_EXPLORED_R + r) * (CD.OLD_SAVE_EXPLORED_R + r):
				bad += 1
	t.check(bad == 0, "old-save settlements touching explored land: %d" % bad)
	# Saved again, the same civs come back (not re-placed).
	var c = Sim.new()
	c.from_dict(JSON.parse_string(JSON.stringify(b.to_dict())))
	t.check(JSON.stringify(c.civs.to_save()) == JSON.stringify(b.civs.to_save()), "old-save civs survive a save/load")
	# A new-format save round-trips exactly.
	var e = Sim.new()
	e.from_dict(JSON.parse_string(JSON.stringify(a.to_dict())))
	t.check(JSON.stringify(e.civs.to_save()) == JSON.stringify(a.civs.to_save()) and e.civs.placed == "seed", "save/load keeps the civs")
	t.check(e.world.tile(int(a.civs.sets.values()[0].x), int(a.civs.sets.values()[0].y)) == a.world.tile(int(a.civs.sets.values()[0].x), int(a.civs.sets.values()[0].y)), "cleared land after load")

## A settlement on the E-W seam works from both sides.
func test_civs_world_wrap_seam(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	var d: Dictionary = a.civs.to_save()
	var sl: Array = d.sets
	var row: Array = sl[0]
	var r := int(row[6])
	row[4] = 3                       # centre x = 3: the site spans both sides of the seam
	var y := int(row[5])
	var w = World.new(77)
	var cv = Civs.new()
	t.check(cv.from_save(d, 77, w), "seam civs loaded")
	var sid := int(row[0])
	var civ_id := int(row[1])
	t.check(cv.owner_at(Defs.WORLD_W - 5, y) == civ_id and cv.owner_at(-5, y) == civ_id and cv.owner_at(8, y) == civ_id, "owner_at both sides of the seam")
	t.check(cv.settlements_in_rect(Defs.WORLD_W - 40, y - 5, 30, 10).has(sid), "settlements_in_rect west of the seam")
	t.check(cv.settlements_in_rect(10, y - 5, 30, 10).has(sid), "settlements_in_rect east of the seam")
	t.check(not cv.settlements_in_rect(Defs.WORLD_W / 2, y - 5, 30, 10).has(sid), "not across the planet")
	var same := true
	var cleared_ok := true
	for dx in range(-r + 3, r - 2):
		var x := 3 + dx                  # relative to the site centre (x = 3): inside r - 3, never the ragged edge
		same = same and w.tile(x, y) == w.tile(x + Defs.WORLD_W, y)
		var tt: int = w.tile(x, y)
		cleared_ok = cleared_ok and tt != T.FOREST and tt != T.BUSH and tt != T.BOULDER
	t.check(same and cleared_ok, "tiles agree across the seam and the site is cleared on both sides")
	var lay: Dictionary = cv.layout(sid, 30 * 3600 * 4)
	var ok := true
	for b in lay.buildings:
		ok = ok and int(b[1]) >= 0 and int(b[1]) < Defs.WORLD_W
	t.check(ok and lay.buildings.size() > 0, "layout x wrapped into the world")

## Far civs cost nothing in the view: the sim runs only their daily macro life (lane civs2: one civ-day
## per due tick), view queries away from them evaluate nothing.
func test_civs_zero_work_for_far_civs(t) -> void:
	var a = Sim.new()
	a.new_game(77)
	var w0: int = a.civs.work_count
	for i in 900:
		a.step()
	t.check(a.civs.work_count == w0, "900 ticks: %d civ evaluations (want 0)" % (a.civs.work_count - w0))
	t.check(a.civs.life.steps <= 1, "900 ticks: %d civ-days of macro life (the first is due at tick %d)" % [a.civs.life.steps, CD.LIFE_PHASE0])
	var h: Vector2i = a.hero_tile()
	var near: Array = a.civs.settlements_in_rect(h.x - 60, h.y - 40, 120, 80)
	t.check(near.is_empty() and a.civs.work_count == w0 and a.civs.plan_count == 0, "nothing near the landing; no plans built")
	var sid: int = a.civs.sets.keys()[0]
	a.civs.layout(sid)
	a.civs.layout(sid)
	t.check(a.civs.plan_count == 1, "a settlement's plan is built once (%d)" % a.civs.plan_count)
