extends RefCounted
## Lane space-ship: what a ship carries between two planets (sim/space/ship.gd, manifest.gd, census.gd).
## 1. small rules, one by one; 2. a trip in every phase saved, loaded and run on beside its copy; 3. 1,000 trips
## between a citizens town and a second planet with nothing lost or doubled; 4. a full ship out of a late-game town.
## Prints "SPACESHIP DIGEST <n>" of the 1,000 trips: Linux and Windows must print the same.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Lockstep = preload("res://net/lockstep.gd")
const DevCity = preload("res://sim/dev_city.gd")
const AD = preload("res://sim/army/army_defs.gd")
const B = preload("res://sim/army/barracks.gd")
const ColonyArmy = preload("res://sim/colony_army.gd")
const Galaxy = preload("res://sim/space/galaxy.gd")
const Ship = preload("res://sim/space/ship.gd")
const Manifest = preload("res://sim/space/manifest.gd")
const Census = preload("res://sim/space/census.gd")
const Families = preload("res://sim/families.gd")
const Hooks = preload("res://tests/test_transport_hooks.gd")

const TRIPS := 1000
const RUN_ON := 3000
const COPY_ON := 1200
const HOME := 0                        # index of the two worlds here
const AWAY := 1

# --- Two worlds ----------------------------------------------------------------------------------------------------

static func _world(sd: int, town: bool, citizens: bool):
	var was: bool = Sim.citizens_new_worlds
	Sim.citizens_new_worlds = citizens
	var s = Sim.new()
	if town:
		s.new_game(sd)
		s.add_player("Sam", "Free Folk", 1)
	else:
		s.new_world(sd)
		s.set_present(0, false)
	Sim.citizens_new_worlds = was
	return s

static func _hash(s) -> int:
	var h := 17
	for nm in Lockstep.slice_names(s):
		h = _mix(h, Lockstep.slice_hash(s, nm))
	return h

static func _mix(h: int, v: int) -> int:
	return (h * 1000003 + (v & 0x7FFFFFFF) + ((v >> 31) & 0x7FFFFFFF)) & 0x3FFFFFFFFFFFFF

static func _step(s, n: int) -> void:
	for i in n:
		s.step()

static func _copy(t, s, what: String):
	var q = Sim.new()
	var err := String(SaveSystem.from_json(SaveSystem.to_json(s, 1), q))
	t.check(err == "", "%s: the copy did not load: %s" % [what, err])
	return q

static func _copy_ships(sh):
	var q = Ship.new()
	q.from_dict(JSON.parse_string(JSON.stringify(sh.to_dict())))
	return q

## n colonists more for a town, each its own household.
static func _grow(s, pid: int, n: int) -> void:
	var c = s.player(pid).colony
	var tiles: Array = Manifest._tiles(c, c.home + Vector2i(2, 0), n)
	for i in n:
		var a: Dictionary = c._new_agent(tiles[i % tiles.size()])
		c.agents.append(a)
		if c.cit_host != null:
			c.cit_host.added(a, 0)

## A squad of n foot soldiers out of the town's grown colonists, as ColonyArmy.recruit makes them. -1 = none.
static func _squad(s, pid: int, cls: int, n: int, left: int, kit: Array, skip: Array = []) -> int:
	var c = s.player(pid).colony
	var picks: Array = []
	for a in c.agents:
		if picks.size() < n and not skip.has(int(a.id)) and Manifest._people_error(c, [int(a.id)], {}) == "" and int(a.get("ls", 0)) != 1:
			picks.append(a)
	if picks.size() < n or c.agents.size() < n + 4:
		return -1
	if c.mil == null:
		c.mil = load(ColonyArmy.SELF_PATH).new()
	var fac := AD.player_faction(pid)
	var sq: int = s.army.squads.create(fac)
	for a in picks:
		ColonyArmy._draft(c, a)
		var u: int = s.army.spawn(B.CLASSES[cls].unit, fac, int(a.x), int(a.y), sq)
		ColonyArmy._set_qual(s.army, u, kit)
		c.mil.sol[u] = [cls, 0, int(s.tick), -1 if left < 0 else int(s.tick) + left, a, kit.duplicate(), []]
	c.mil._refresh_grad()
	return sq

## A tile the ship can land on for pid: near his town, or anywhere when he has none. (-1, -1) = none found.
static func _place(s, pid: int, load_: Dictionary, rng: RandomNumberGenerator) -> Vector2i:
	var p = s.player(pid)
	if p == null or p.colony == null:
		for i in 12:                          # Sim.find_landing asks for less than Landing.report (no water in reach)
			var q := Vector2i(rng.randi_range(0, Defs.WORLD_W - 1), Defs.WORLD_H / 2 + rng.randi_range(-60, 60))
			q = s.find_landing(q.x, q.y)
			if Manifest.put_error(s, pid, load_, q) == "":
				return q
		return Vector2i(-1, -1)
	for i in 60:
		var h: Vector2i = p.colony.home
		var q := Vector2i(posmod(h.x + rng.randi_range(-60, 60), Defs.WORLD_W), h.y + rng.randi_range(-60, 60))
		if s.world.passable(q.x, q.y) and Manifest.put_error(s, pid, load_, q) == "":
			return q
	return Manifest.near_town(s, pid, load_)

static func _all(sums: Array, sh) -> Dictionary:
	var d := Census.add(sums[0], sums[1])
	for r in sh.rows:
		d = Census.add(d, Census.of_load(r.load))
	return d

# --- 1. The rules, one by one ----------------------------------------------------------------------------------------

func test_ship_rows(t) -> void:
	var sh = Ship.new()
	t.check(sh.is_empty() and sh.to_dict().is_empty() and sh.canonical().is_empty(), "no ships must write nothing")
	var id: int = sh.add(0, 0, 5, 100)
	t.check(sh.launch(id, 5, 100, 0) == Ship.E_SAME, "a trip to the same planet")
	t.check(sh.choose(id, Vector2i(1, 2)) == Ship.E_NOT_LEFT, "a tile picked before the start")
	t.check(sh.launch(id, 6, 100, 1) == "" and sh.launch(id, 6, 100, 1) == Ship.E_NOT_LOADING, "launch once")
	var r: Dictionary = sh.ship(id)
	t.check(int(r.t1) == 100 + Ship.TRIP_MIN, "a trip is never shorter than 2 minutes")
	t.check(sh.phase(r, 101) == Ship.Ph.WAY and sh.phase(r, int(r.t1)) == Ship.Ph.WAITING, "phases by tick")
	t.check(sh.progress(r, 100) == 0 and sh.progress(r, int(r.t1)) == 1000 and sh.progress(r, 100 + Ship.TRIP_MIN / 2) == 500, "progress")
	t.check(sh.choose(id, Vector2i(7, 8)) == "" and sh.spot(r) == Vector2i(7, 8), "the landing tile")
	t.check(sh.turn_round(id, 200) == Ship.E_FLYING, "no turning round in flight")
	var q = _copy_ships(sh)
	t.check(q.canonical() == sh.canonical() and JSON.stringify(q.to_dict()) == JSON.stringify(sh.to_dict()), "save and load")
	var gal = Galaxy.new(77)
	var bodies: PackedInt32Array = gal.body_ids(0)
	t.check(bodies.size() > 1, "a star with planets")
	for a in bodies:
		for b in bodies:
			var n: int = Ship.trip_ticks(gal, a, b)
			t.check(n >= 3600 and n <= 7200, "trip %d to %d takes %d ticks" % [a, b, n])

## A ship row in a file that says nothing of the landing tile, or something odd: no tile is picked, and the ship flies on.
func test_a_row_without_a_tile(t) -> void:
	var sh = Ship.new()
	var id: int = sh.add(0, 0, 5, 100)
	sh.launch(id, 6, 100, 1)
	for odd in [null, [], [3], [1, 2, 3], ["a", "b"], "x", 7, {"x": 1}]:
		var d: Dictionary = sh.to_dict().duplicate(true)
		if odd == null:
			d.rows[0].erase("at")
		else:
			d.rows[0]["at"] = odd
		var q = Ship.new()
		q.from_dict(d)
		var r: Dictionary = q.ship(id)
		t.check(r.get("at") is Array and (r.at as Array).is_empty(), "%s: no tile, not %s" % [odd, r.get("at")])
		if r.has("at") and r.at is Array:
			t.check(q.spot(r) == Vector2i(-1, -1) and q.canonical() == sh.canonical(), "%s: the ship is as it was" % [odd])
			t.check(q.choose(id, Vector2i(7, 8)) == "" and q.spot(r) == Vector2i(7, 8), "%s: and a tile can be picked" % [odd])

## A hero on a ferry can't step onto a rocket as well.
func test_a_riding_hero_stays_off(t) -> void:
	var d := Hooks.hero_setup()
	var s = d[0]
	s.enqueue(Hooks.Commands.board(s.tick, d[3], d[4]))
	s.step()
	t.check(s.hero_riding(0), "setup: he is on the ferry")
	var load_ := {}
	var h := _hash(s)
	var why := Manifest.lift(s, 0, {"hero": true}, load_)
	t.check(why.begins_with("You are riding"), "refused, with the reason: '%s'" % why)
	t.check(load_.is_empty() and _hash(s) == h and s.player(0).present and s.hero_riding(0), "and nothing changed")

func test_refusals_and_founding(t) -> void:
	for citizens in [false, true]:
		var nm := "citizens" if citizens else "plain"
		var a = _world(9001, true, citizens)
		var b = _world(9002, false, citizens)
		_step(a, 40)
		_step(b, 10)
		_grow(a, 0, 12)
		var c = a.player(0).colony
		var ids: Array = c.agents.map(func(x): return int(x.id))
		var load_ := {}
		var h := _hash(a)
		for want in [{}, {"people": [999999]}, {"people": ids}, {"people": "x"}, {"goods": [[2, 1, 1]]}, {"goods": [[2, 401]]},
				{"goods": [[5, 399]]}, {"squads": [3]}, {"hero": true, "people": ids.slice(0, 9)}, {"goods": [[-1, 1]]},
				{"goods": [[[], 1]]}, {"goods": [[2, "x"]]}, {"people": [null, []]}, {"squads": [{}]}, {"hero": "x"}]:
			var why := Manifest.lift(a, 0, want, load_)
			t.check(why != "" and why.ends_with(".") and not why.contains("-"), "%s: %s gives '%s'" % [nm, str(want).left(60), why])
			t.check(load_.is_empty() and _hash(a) == h, "%s: a refused lift changed something: %s" % [nm, str(want).left(60)])
		t.check(Manifest.lift(a, 7, {"hero": true}, load_) == Manifest.E_PLAYER, nm + ": no such player")
		# goods alone found nothing
		var before := Census.add(Census.of_sim(a), Census.of_sim(b))
		var free := mini(20, Manifest.free_goods(c, 2))
		t.check(free > 0, nm + ": no food in the crate")
		t.check(Manifest.lift(a, 0, {"goods": [[2, free]]}, load_) == "", nm + ": goods")
		var rng := RandomNumberGenerator.new()
		rng.seed = 5
		var spot: Vector2i = b.find_landing(500, Defs.WORLD_H / 2)
		var hb := _hash(b)
		t.check(Manifest.put(b, 0, load_, spot) == Manifest.E_FOUND and _hash(b) == hb, nm + ": goods must not found a town")
		t.check(Manifest.put(b, 0, load_) == Manifest.E_PICK, nm + ": no pad yet")
		t.check(Manifest.put(b, 3, load_, spot) == Manifest.E_FULL, nm + ": a gap in the players")
		a.pack = {}
		t.check(a.pack_add(5, 3) == 3 and a.pack_add(2, 4) == 4, nm + ": flour and food for the bag")
		a._flush_hero()
		before = Census.add(Census.add(Census.of_sim(a), Census.of_sim(b)), Census.of_load(load_))
		t.check(Manifest.lift(a, 0, {"hero": true, "people": ids.slice(0, 5)}, load_) == "", nm + ": hero and people")
		t.check(a.pack_count_for(5, 0) == 0 and a.pack_count_for(2, 0) == 0, nm + ": the bag went along")
		t.check(not a.player(0).present, nm + ": the hero left")
		t.check(Manifest.lift(a, 0, {"hero": true}, load_) == Manifest.E_HERO_ABOARD, nm + ": twice aboard")
		t.check(Census.diff(before, Census.add(Census.add(Census.of_sim(a), Census.of_sim(b)), Census.of_load(load_))).is_empty(),
			nm + ": lift lost something")
		var why2 := Manifest.put(b, 0, load_, spot)
		t.check(why2 == "" and load_.is_empty(), "%s: landing: '%s', left %s" % [nm, why2, str(load_).left(80)])
		var d := Census.diff(before, Census.add(Census.of_sim(a), Census.of_sim(b)))
		t.check(d.is_empty(), "%s: the first landing: %s" % [nm, str(d)])
		t.check(b.pack_count_for(5, 0) == 3 and b.pack_count_for(2, 0) == 4, "%s: the bag on the other side: %s" % [nm, str(b.pack)])
		var cb = b.player(0).colony
		t.check(cb != null and cb.agents.size() == 5 and b.player(0).present, nm + ": the second town")
		_step(b, 400)
		t.check(cb.agents.size() == 5, "%s: %d people after 400 ticks, 5 landed" % [nm, cb.agents.size()])
		# player 1 is new on planet B
		var l1 := {}
		t.check(Manifest.lift(a, 1, {"hero": true}, l1) == "", nm + ": player 1 leaves")
		t.check(Manifest.put(b, 1, l1, b.find_landing(900, Defs.WORLD_H / 2)) == "", nm + ": player 1 lands")
		t.check(b.players.size() == 2 and b.player(1).present and b.player(1).colony == null and b.player(1).name == "Sam", nm + ": a visitor")
		# he looks around, then his people come after him: he stays where he stands and keeps his map
		b._flush_hero()
		var v = b.player(1)
		v.explore.waypoints.append({"id": v.explore.wp_next, "name": "Camp", "color": 1, "x": int(v.hero.x) / Defs.SUB,
			"y": int(v.hero.y) / Defs.SUB, "hidden": false, "auto": ""})
		v.explore.wp_next += 1
		var seen0: int = v.explore.masks.size()
		var wps: int = v.explore.waypoints.size()
		var stood := [v.hero.x, v.hero.y]
		var l3 := {}
		t.check(Manifest.lift(a, 0, {"hero": false, "people": [int(c.agents[0].id)]}, l3) == "", nm + ": one more leaves")
		var why3 := Manifest.put(b, 1, l3, _place(b, 1, l3, rng))
		b._flush_hero()
		t.check(why3 == "" and v.colony != null and v.colony.agents.size() == 1, "%s: his town: '%s'" % [nm, why3])
		t.check([v.hero.x, v.hero.y] == stood and v.explore.masks.size() >= seen0 and v.explore.waypoints.size() == wps + 1,
			nm + ": a founding moved the hero or lost his map")
		# lost with the hero aboard
		t.check(Manifest.lift(b, 0, {"hero": true, "people": [int(cb.agents[0].id)]}, l1) == "", nm + ": back")
		t.check(Manifest.lose(a, 0, l1) == "" and l1.is_empty() and a.player(0).present, nm + ": the hero lives")
		_step(a, 300)
		_step(b, 300)
		t.check(Census.books(a) == "" and Census.books(b) == "", "%s: books '%s' '%s'" % [nm, Census.books(a), Census.books(b)])

## A family stays a family, a baby on the way comes along, a soldier keeps its rank, kit and packs.
func test_families_and_squads(t) -> void:
	var a = _world(9101, true, true)
	var b = _world(9102, false, true)
	_step(a, 60)
	_grow(a, 0, 16)
	var c = a.player(0).colony
	var fam: Array = []
	for hid in c.cit.hh.members.size():
		var m: Array = Array(c.cit.hh.members[hid])
		if m.size() >= 2 and fam.is_empty():
			fam = m
	if fam.is_empty():
		var x: Dictionary = c._new_agent(c.home + Vector2i(2, 0))
		c.agents.append(x)
		var first := int(c.agents[0].id)
		c.cit_host.added(x, first, true)
		fam = [first, int(x.id)]
	fam = fam.slice(0, 5)
	c.families.pregnant.append([int(a.tick) + 5000, 0, int(fam[0])])
	var sq := _squad(a, 0, 1, 4, 700, [0, 1], fam)
	t.check(sq >= 0, "a squad")
	var sums := Census.add(Census.of_sim(a), Census.of_sim(b))
	var load_ := {}
	var why := Manifest.lift(a, 0, {"people": fam, "squads": [sq]}, load_)
	t.check(why == "", "the family %s and the squad board: '%s'" % [str(fam), why])
	var spot: Vector2i = b.find_landing(1500, Defs.WORLD_H / 2)
	why = Manifest.put(b, 0, load_, spot, {"name": "x", "civ": "y", "color": 0})
	t.check(why == "", "they land without the hero: '%s'" % why)
	var d := Census.diff(sums, Census.add(Census.of_sim(a), Census.of_sim(b)))
	t.check(d.is_empty(), "family and squad: %s" % str(d))
	var cb = b.player(0).colony
	var hh := {}
	for x in cb.agents:
		hh[cb.cit.household_of(int(x.id))] = true
	t.check(cb.agents.size() == fam.size() and hh.size() == 1 and not hh.has(0) and not hh.has(-1), "one household: %s" % str(hh))
	t.check(cb.mil != null and cb.mil.sol.size() == 4 and c.mil == null, "4 soldiers moved")
	t.check(cb.families.pregnant.size() == 1 and int(cb.families.pregnant[0][0]) - int(b.tick) == 5000, "the baby")
	_step(a, 800)
	_step(b, 800)
	t.check(cb.mil != null and cb.mil.sol.values().all(func(r): return int(r[ColonyArmy.R_GRAD]) == -1), "training ends there")
	t.check(Census.books(b) == "", "books: " + Census.books(b))

## Soldiers who carry goods out of a fallen town (sim/civs/town_fight.gd bags) don't board: the goods would be gone.
func test_squad_with_loot_stays(t) -> void:
	var a = _world(9101, true, true)
	_step(a, 60)
	_grow(a, 0, 16)
	var sq := _squad(a, 0, 1, 4, 700, [0, 1])
	t.check(sq >= 0 and a.town_fight != null, "a squad")
	if sq < 0 or a.town_fight == null:
		return
	var cid: int = a.civs.civ_ids()[0]
	var bag := {"pid": 0, "civ": cid, "sid": int(a.civs.civs[cid].settlements[0]), "us": [int(a.army.squads.members[sq][2])],
		"loot": [Defs.Res.LOGS, 5], "got": [], "told": 0}
	a.town_fight.bags.append(bag)
	var load_ := {}
	var why := Manifest.lift(a, 0, {"squads": [sq]}, load_)
	t.check(why == Manifest.E_SQUAD_BUSY and load_.is_empty() and a.army.squads.size(sq) == 4, "one of them carries loot: '%s'" % why)
	t.check(a.town_fight.bags == [bag], "he still has it")
	a.town_fight.bags.clear()
	why = Manifest.lift(a, 0, {"squads": [sq]}, load_)
	t.check(why == "" and load_.squads[0].men.size() == 4, "with empty hands they board: '%s'" % why)

# --- 2 and 3. A thousand trips -----------------------------------------------------------------------------------------

func test_thousand_trips(t) -> void:
	var ms0 := Time.get_ticks_msec()
	var sims: Array = [_world(9201, true, true), _world(9202, false, true)]
	var set_up: Dictionary = DevCity.setup_new(sims[0], 24, false)
	t.check(sims[0].player(0).colony.agents.size() > 30, "the town: %s" % str(set_up).left(200))
	_step(sims[0], 200)
	var gal = Galaxy.new(77)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261222
	var sh = Ship.new()
	var n := {"trips": 0, "lost": 0, "lifts": 0, "refused lifts": 0, "refused landings": 0, "people": 0, "squads": 0,
		"soldiers": 0, "goods": 0, "heroes": 0, "copies": 0, "left aboard": 0}
	var why_n := {}
	var copied := {}                    # phase -> times a copy of everything was run on
	var now := 0
	var dig := 1
	var bad := 0
	var rounds := 0
	while int(n.trips) < TRIPS and rounds < 12000 and bad < 5:
		rounds += 1
		now += rng.randi_range(200, 900)
		for s in sims:
			_step(s, rng.randi_range(0, 2))
		for i in 2:
			_supply(sims[i], i, rng)
		if sh.rows.size() < 6:
			var where := rng.randi_range(0, 1)
			sh.add(rng.randi_range(0, 1), 0, where, now)
		if rounds % 3 == 0:
			var q = _copy_ships(sh)
			if q.canonical() != sh.canonical():
				bad += 1
				t.check(false, "round %d: the ships changed in a save" % rounds)
			sh = q
		var sums: Array = [{}, {}]      # each planet's count and hash, taken again after a step that was given the planet
		var h: Array = [0, 0]           # 0 = not known
		for id in sh.rows.map(func(r): return int(r.id)):
			var r: Dictionary = sh.ship(id)
			var ph: int = sh.phase(r, now)
			if int(copied.get(ph, 0)) < 1 and int(n.trips) > 20 * (ph + 1):
				copied[ph] = 1
				n.copies += 1
				sims = _run_copies(t, sims, sh, "phase " + Ship.PH_NAME[ph])
				sums = [{}, {}]
				h = [0, 0]
			for i in 2:
				if h[i] == 0:
					h[i] = _hash(sims[i])
					sums[i] = Census.of_sim(sims[i])
			var before := _all(sums, sh)
			var gone := {}
			var held := JSON.stringify(sh.to_dict())
			var why := ""
			var op := ""
			match ph:
				Ship.Ph.LOADING:
					if (r.load as Dictionary).is_empty() or rng.randi_range(0, 2) == 0:
						op = "lift"
						why = Manifest.load_ship(sh, id, sims[int(r.from)], _want(sims[int(r.from)], int(r.pid), rng))
						n["lifts" if why == "" else "refused lifts"] += 1
					else:
						op = "launch"
						why = sh.launch(id, 1 - int(r.from), now, rng.randi_range(3000, 8000))
				Ship.Ph.WAY:
					op = "choose"
					why = sh.choose(id, Vector2i(rng.randi_range(-1, Defs.WORLD_W - 1), rng.randi_range(0, Defs.WORLD_H - 1)))
				Ship.Ph.WAITING:
					if rng.randi_range(0, 99) < 7:
						op = "lose"
						gone = Census.of_load(r.load)
						var had: bool = (r.load as Dictionary).has("hero")
						var at: int = _home_of(sims, int(r.pid), int(r.from))
						why = Manifest.lose_ship(sh, id, sims[at])
						if had:                # he comes back healthy with an empty bag
							gone.erase("heroes")
							gone["hero hp"] = int(gone["hero hp"]) - Defs.HERO_HP
						n.lost += 1
						n.trips += 1
					else:
						op = "land"
						if rng.randi_range(0, 3) > 0:
							sh.choose(id, _place(sims[int(r.to)], int(r.pid), r.load, rng))
							held = JSON.stringify(sh.to_dict())
						var l: Dictionary = r.load
						var c4 := [(l.get("people", []) as Array).size(), (l.get("squads", []) as Array).size(),
							Manifest.soldiers_in(l), Manifest.goods_in(l), 1 if l.has("hero") else 0]
						why = Manifest.land_ship(sh, id, sims[int(r.to)], now, {"name": "Sam", "civ": "Free Folk", "color": 1})
						if why == "":
							n.trips += 1
							for k in 5:
								n[["people", "squads", "soldiers", "goods", "heroes"][k]] += c4[k]
							n["left aboard"] += Manifest.goods_in(r.load)
						else:
							n["refused landings"] += 1
				Ship.Ph.LANDED:
					if not (r.load as Dictionary).is_empty() and rng.randi_range(0, 1) == 0:
						op = "unload"
						Manifest.unload(sims[int(r.to)], int(r.pid), r.load)
					elif (r.load as Dictionary).is_empty() and rng.randi_range(0, 3) == 0:
						op = "drop"
						t.check(sh.drop(id), "an empty ship could not be dropped")
					else:
						op = "turn"
						why = sh.turn_round(id, now)
				Ship.Ph.LOST:
					op = "drop"
					t.check(sh.drop(id), "a lost ship could not be dropped")
			if op in ["lift", "land", "lose", "unload"]:      # the other steps are never given a planet
				for i in 2:
					var now_h := _hash(sims[i])
					if now_h != h[i]:
						if why != "":
							bad += 1
							t.check(false, "round %d: refused %s changed planet %d: %s" % [rounds, op, i, why])
						h[i] = now_h
						sums[i] = Census.of_sim(sims[i])
			var after := Census.add(_all(sums, sh), gone)
			var d := Census.diff(before, after)
			if not d.is_empty():
				bad += 1
				t.check(false, "round %d ship %d %s ('%s'): %s" % [rounds, id, op, why, str(d.slice(0, 8))])
			if why != "":
				why_n[why] = int(why_n.get(why, 0)) + 1
				if JSON.stringify(sh.to_dict()) != held:
					bad += 1
					t.check(false, "round %d: refused %s changed the ships: %s" % [rounds, op, why])
			if why == "" and op in ["lift", "land", "lose", "unload"]:
				for s in sims:
					var bk := Census.books(s)
					if bk != "":
						bad += 1
						t.check(false, "round %d after %s: %s" % [rounds, op, bk])
			dig = _mix(_mix(dig, hash(op + why)), int(after.get("people", 0)) * 1000 + id)
		if bad >= 5:
			break
	for s in sims:
		dig = _mix(dig, _hash(s))
	dig = _mix(dig, hash(JSON.stringify(sh.to_dict())))
	print("SPACESHIP TRIPS %s in %d rounds, planets at tick %d and %d, %d ms" % [str(n), rounds, sims[0].tick, sims[1].tick,
		Time.get_ticks_msec() - ms0])
	print("SPACESHIP REFUSED %s" % str(why_n))
	print("SPACESHIP DIGEST %d" % dig)
	t.check(int(n.trips) >= TRIPS, "only %d trips" % int(n.trips))
	t.check(copied.size() == 5, "copies ran on in phases %s only" % str(copied.keys()))
	t.check(int(n.lost) > 20 and int(n["refused lifts"]) > 50 and int(n["refused landings"]) > 20 and int(n.squads) > 20
		and int(n.people) > 200 and int(n.goods) > 1000 and int(n.heroes) > 50, "the trips are too much alike: %s" % str(n))
	for s in sims:
		_step(s, RUN_ON)
		t.check(Census.books(s) == "", "books after %d ticks: %s" % [RUN_ON, Census.books(s)])
	print("SPACESHIP RUN-ON DIGEST %d" % _mix(_hash(sims[0]), _hash(sims[1])))

static func _home_of(sims: Array, pid: int, from: int) -> int:
	for b in [from, 1 - from]:
		var p = sims[b].player(pid)
		if p != null and p.colony != null:
			return b
	return HOME

## What differs in the players of two Sims, in words short enough for a log line.
static func _unlike(a, b) -> String:
	var out: Array = []
	for pid in mini(a.players.size(), b.players.size()):
		var x: Array = a.player_state(pid, false)
		var y: Array = b.player_state(pid, false)
		if x.size() != y.size():
			out.append("p%d has %d parts, the copy %d" % [pid, x.size(), y.size()])
		for i in mini(x.size(), y.size()):
			if str(x[i]) == str(y[i]):
				continue
			if x[i] is Array and y[i] is Array:
				for j in maxi(x[i].size(), y[i].size()):
					var u := str(x[i][j]) if j < x[i].size() else "nothing"
					var v := str(y[i][j]) if j < y[i].size() else "nothing"
					if u != v:
						var k := 0
						while k < mini(u.length(), v.length()) and u[k] == v[k]:
							k += 1
						out.append("p%d part %d.%d at %d: %s | %s" % [pid, i, j, k, u.substr(maxi(0, k - 40), 110), v.substr(maxi(0, k - 40), 110)])
			else:
				out.append("p%d part %d: %s | %s" % [pid, i, str(x[i]).left(80), str(y[i]).left(80)])
	return str(out.slice(0, 5))

## Everything saved and loaded: the same hash now and after COPY_ON ticks. The copies carry on as the worlds.
static func _run_copies(t, sims: Array, sh, what: String) -> Array:
	var out: Array = []
	for i in 2:
		var q = _copy(t, sims[i], what)
		t.check(_hash(q) == _hash(sims[i]), "%s, planet %d: the copy differs at once: %s" % [what, i, _unlike(sims[i], q)])
		_step(q, COPY_ON)
		_step(sims[i], COPY_ON)
		var diff: Array = []
		for nm in Lockstep.slice_names(q):
			if Lockstep.slice_hash(q, nm) != Lockstep.slice_hash(sims[i], nm):
				diff.append(nm)
		t.check(diff.is_empty(), "%s, planet %d: the copy differs after %d ticks: %s" % [what, i, COPY_ON, str(diff)])
		out.append(q)
	t.check(_copy_ships(sh).canonical() == sh.canonical(), what + ": the ships' copy differs")
	return out

## Keep both towns alive: people, goods and squads made here (before the counting).
static func _supply(s, i: int, rng: RandomNumberGenerator) -> void:
	s._flush_hero()
	for p in s.players:
		var c = p.colony
		if p.present and rng.randi_range(0, 7) == 0:
			p.hero.pack[Defs.RES_IDS[rng.randi_range(0, 6)]] = rng.randi_range(1, 9)
			_sync_pack(s, p)
		if c == null:
			continue
		if c.agents.size() < (36 if i == HOME else 6):
			_grow(s, p.pid, 4)
		if rng.randi_range(0, 9) == 0:
			for r in [2, 0, 3, 6]:
				if int(c.stock[r]) < 150:
					c.deposit_goods(r, 60)
		if (c.mil == null or c.mil.sol.size() < 14) and rng.randi_range(0, 5) == 0:
			var kit: Array = [] if rng.randi_range(0, 1) == 0 else [rng.randi_range(0, 5), rng.randi_range(0, 2)]
			_squad(s, p.pid, [0, 1, 3, 4][rng.randi_range(0, 3)], rng.randi_range(1, 5), [-1, 900][rng.randi_range(0, 1)], kit)

## A random wish, often one that must be refused.
static func _want(s, pid: int, rng: RandomNumberGenerator) -> Dictionary:
	var out := {}
	var p = s.player(pid)
	if rng.randi_range(0, 2) == 0:
		out["hero"] = true
	var c = p.colony if p != null else null
	if c == null:
		if rng.randi_range(0, 4) == 0:
			out["goods"] = [[2, 5]]
		return out
	if rng.randi_range(0, 3) > 0 and not c.agents.is_empty():
		var ids: Array = []
		for k in rng.randi_range(1, 9 if rng.randi_range(0, 9) == 0 else 4):
			var a: Dictionary = c.agents[rng.randi_range(0, c.agents.size() - 1)]
			if not ids.has(int(a.id)):
				ids.append(int(a.id))
			if c.cit != null and rng.randi_range(0, 1) == 0:      # with some of its family
				for m in c.cit.hh.members[c.cit.household_of(int(a.id))]:
					if ids.size() < 6 and not ids.has(int(m)) and c.agent(int(m)) != null:
						ids.append(int(m))
		if rng.randi_range(0, 19) == 0:
			ids.append(987654)
		out["people"] = ids
	if c.mil != null and rng.randi_range(0, 2) == 0:
		var us: Array = c.mil.sol.keys()
		out["squads"] = [int(s.army.squad[us[rng.randi_range(0, us.size() - 1)]])]
	if rng.randi_range(0, 2) > 0:
		var g: Array = []
		for k in rng.randi_range(1, 3):
			var r := rng.randi_range(0, 12)
			g.append([r, mini(rng.randi_range(1, 90), Manifest.free_goods(c, r) + (5 if rng.randi_range(0, 9) == 0 else 0))])
		out["goods"] = g
	return out

## The test put something in a bag: the acting player's bag lives in the Sim's own fields.
static func _sync_pack(s, p) -> void:
	if int(s._acting) == int(p.pid):
		s.pack = p.hero.pack.duplicate()

# --- 4. A late-game town -----------------------------------------------------------------------------------------------

func test_full_ship_late_game(t) -> void:
	_full_ship(t, 56)                      # 196 colonists, the most a real town holds (POP_MAX 200)
	_full_ship(t, DevCity.FAMILIES)        # 420: for the cost only, and it takes nobody in

func _full_ship(t, families: int) -> void:
	var a = _world(9301, true, true)
	var b = _world(9302, false, true)
	DevCity.setup_new(a, families, false)
	_step(a, 600)
	var c = a.player(0).colony
	var sq := _squad(a, 0, 1, 12, -1, [0, 1])
	var ids: Array = []
	for x in c.agents:
		if ids.size() < 8 and Manifest._people_error(c, [int(x.id)], {}) == "":
			ids.append(int(x.id))
	var goods: Array = []
	var left := Manifest.MAX_GOODS
	for r in Defs.RES_COUNT:
		var k := mini(left, mini(100, Manifest.free_goods(c, r)))
		if k > 0:
			goods.append([r, k])
			left -= k
	var before := Census.add(Census.of_sim(a), Census.of_sim(b))
	var load_ := {}
	var t0 := Time.get_ticks_usec()
	var why := Manifest.lift(a, 0, {"hero": true, "people": ids, "squads": [sq], "goods": goods}, load_)
	var t1 := Time.get_ticks_usec()
	t.check(why == "" and left == 0, "a full ship: '%s', %d goods short" % [why, left])
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var spot := _place(b, 0, load_, rng)
	var t2 := Time.get_ticks_usec()
	why = Manifest.put(b, 0, load_, spot)
	var t3 := Time.get_ticks_usec()
	t.check(why == "", "landing: '%s'" % why)
	var d := Census.diff(before, Census.add(Census.add(Census.of_sim(a), Census.of_sim(b)), Census.of_load(load_)))
	t.check(d.is_empty(), "a full ship: %s" % str(d))
	# and home again into the big town
	var cb = b.player(0).colony
	var l2 := {}
	var stays := -1                          # one grown colonist keeps the new town
	for x in cb.agents:
		if stays < 0 and Families.can_work(x):
			stays = int(x.id)
	var back: Array = cb.agents.map(func(x): return int(x.id)).filter(func(i): return i != stays)
	var sq2: Array = [] if cb.mil == null else [int(b.army.squad[cb.mil.sol.keys()[0]])]
	t.check(back.size() > 0, "nobody to take home")
	why = Manifest.lift(b, 0, {"hero": true, "people": back, "squads": sq2}, l2)
	t.check(why == "", "back aboard: '%s' %s" % [why, str(back)])
	var t6 := Time.get_ticks_usec()
	var at := Manifest.near_town(a, 0, l2)
	print("SPACESHIP MS find ground by the big town: %.2f, %s, %d tiles from the crate" % [
		(Time.get_ticks_usec() - t6) / 1000.0, str(at), Defs.tile_dist(at, c.home)])
	if c.population() > Defs.POP_MAX:
		t.check(at.x < 0 and Manifest.put_error(a, 0, l2, _clear_near(a, c.home)) == Manifest.E_POP, "a town over the cap took them in")
		print("SPACESHIP MS town of %d: lift %.2f, put with a new town %.2f" % [c.population(), (t1 - t0) / 1000.0, (t3 - t2) / 1000.0])
		return
	var t4 := Time.get_ticks_usec()
	why = Manifest.put(a, 0, l2, at)
	var t5 := Time.get_ticks_usec()
	t.check(why == "", "home again: '%s'" % why)
	print("SPACESHIP MS town of %d: lift %.2f, put with a new town %.2f, put back in the big town %.2f" % [c.population(),
		(t1 - t0) / 1000.0, (t3 - t2) / 1000.0, (t5 - t4) / 1000.0])

## A tile the ground check itself accepts for player 0, whatever the town says.
static func _clear_near(s, home: Vector2i) -> Vector2i:
	for r in range(0, 60, 3):
		for oy in range(-r, r + 1, 3):
			for ox in range(-r, r + 1, 3):
				var q := Vector2i(posmod(home.x + ox, Defs.WORLD_W), home.y + oy)
				if Manifest.put_error(s, 0, {"hero": {}}, q) == "":
					return q
	return Vector2i(-1, -1)
