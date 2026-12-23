extends RefCounted
## sim/civs/civ_landing.gd (lane war-l7): an angry civ on another landmass sails, lands, robs and sails home.
## A gen 2 world (gen 1, which test_civ_war's worlds are, has no ocean and one landmass); the colony is put on another
## landmass than the civ's, near a coast, in reach of the civ.

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const Landing = preload("res://sim/civs/civ_landing.gd")
const Raids = preload("res://sim/army/raids.gd")
const AD = preload("res://sim/army/army_defs.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const TW = preload("res://tests/test_civ_war.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const TF = preload("res://tests/test_town_fight.gd")
const TS = preload("res://tests/test_civ_siege.gd")
const DAY := Defs.DAY_TICKS
const St = CivWar.St
const Ph = Landing.Ph

static var _home := Vector2i(-1, -1)

static func _row() -> Dictionary:
	var q := {}
	for k in Landing.K_INT:
		q[k] = 0
	for k in Landing.K_ARR:
		q[k] = []
	return q

static var _pick := []       # [seed, civ id] of the first world that has such a place

## [sim, civ id]: the civ on its own land with tech 3, the town of player 0 on another landmass by the sea.
static func _island(t, bandits := false) -> Array:
	for seed in ([_pick[0]] if not _pick.is_empty() else [77, 4242, 9001, 5, 11, 1, 2, 3]):
		var s = Sim.new()
		s.new_game(seed, -1, -1, 2)
		for cid in ([_pick[1]] if not _pick.is_empty() else s.civs.civ_ids()):
			var c = s.civs.life.civ[cid]
			if not s.civs.life.alive(cid) or (_home.x < 0 and not _find(s, c)):
				continue
			if _pick.is_empty():
				_pick = [seed, cid]
				print("SAY island town at %s, seed %d civ %d at (%d, %d), %d tiles away" % [_home, seed, cid, c.x, c.y, CivWar._dist(c.x, c.y, _home.x, _home.y)])
			s.colony.home = _home
			for k in s.civs.civ_ids():
				s.players[0].trade.meet(s, k, "test")
			s.tick = Raids.PROTECTION_TICKS + 5 * DAY
			s.diplo = Diplo.new() if s.diplo == null else s.diplo
			s.civs.advance_to(s.tick, s.colony)
			s.raids.set_colony(0, _home.x, _home.y, 100, 0, 0, false)
			if not bandits:
				s.raids._next_event = 1 << 50
			TW._rich(s, cid)
			c.tech = 3
			return [s, cid]
	t.check(false, "no island with a beach in reach")
	return [null, -1]

## Sets _home: a dry place on other land than the civ's, its reach and no further, with a beach the craft can get to.
static func _find(s, c) -> bool:
	var g = s.world.gen
	var own: int = g.land_label(posmod(c.x, Defs.WORLD_W), c.y)
	if own < 0:
		return false
	var tries := 0
	var l := Landing.new()
	for ring in range(2, CivWar.REACH_TILES / 64):
		for j in range(-ring, ring + 1):
			for i in range(-ring, ring + 1):
				if maxi(absi(i), absi(j)) != ring:
					continue
				var p := Vector2i(posmod(c.x + i * 64, Defs.WORLD_W), c.y + j * 64)
				if p.y < 200 or p.y > Defs.WORLD_H - 200:
					continue
				var lab: int = g.land_label(p.x, p.y)
				if lab < 0 or lab == own or g.coast_dist(p.x, p.y, 4) < 0 or not Landing._dry(s, p.x, p.y):
					continue
				for d in Landing.DIRS:
					var b: Array = l._beach(s, p, d)
					if b.is_empty():
						continue
					if l._route(s, _row(), b, d):
						_home = p
						return true
					tries += 1
					if tries > 60:
						return false
					break                    # (one beach a place is enough to look at)
	return false

static func _q(s, cid: int) -> Dictionary:
	return s.civ_war.sea.rows.get(cid, {})

static func _ph(s, cid: int) -> int:
	return int(_q(s, cid).get("ph", -1))

## An angry civ in state `stop`.
static func _angry(t, stop: int, bandits := false) -> Array:
	var w := _island(t, bandits)
	var s = w[0]
	if s == null:
		return w
	TW._anger(s, w[1])
	if not TW._go(t, s, s.tick + 16 * DAY, w[1], stop):
		t.check(false, "never in state %d (is %d, phase %d, %s)" % [stop, TW._state(s, w[1]), _ph(s, w[1]), s.players[0].trade.news.slice(-3)])
		return [null, -1]
	return w

## Steps the sim until the trip is in phase `ph` (or `n` ticks went by). Every man who gets off a craft stands on dry
## land that tick, and nobody stays in water later: he may swim a river on his way, WADE_MAX tiles and one more beside
## the line. Measured: the slowest men take about 78 ticks a tile, 314 ticks for 4 tiles.
static func _to(t, s, cid: int, ph: int, n := 24000) -> bool:
	var wet := {}
	var aboard := {}
	for i in n:
		if _ph(s, cid) == ph:
			return true
		s.step()
		if (_ph(s, cid) == Ph.IN or not aboard.is_empty()) and s.civ_war.rows.has(cid):
			for u in s.civ_war._units(s, s.civ_war.rows[cid]):
				if s.army.ships.riding.has(u):
					aboard[u] = true
				elif aboard.erase(u) and s.world.terrain_peek(s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB) == Defs.Terrain.WATER:
					t.check(false, "soldier %d was put on water at %d, %d" % [u, s.army.x[u] / AD.SUB, s.army.y[u] / AD.SUB])
					return false
			if _ph(s, cid) != Ph.IN:
				aboard.clear()
		if i % 10 == 0 and s.civ_war.rows.has(cid):
			for u in s.civ_war._units(s, s.civ_war.rows[cid]):
				var x: int = s.army.x[u] / AD.SUB
				var y: int = s.army.y[u] / AD.SUB
				if not s.army.ships.riding.has(u) and s.world.terrain_peek(x, y) == Defs.Terrain.WATER:
					wet[u] = int(wet.get(u, 0)) + 1
					if int(wet[u]) > (Landing.WADE_MAX + 1) * 8:
						t.check(false, "soldier %d stays in water at %d, %d in phase %d" % [u, x, y, _ph(s, cid)])
						return false
				else:
					wet.erase(u)
	return _ph(s, cid) == ph

static func _boats(s, cid: int) -> Array:
	var out := []
	for sq in _q(s, cid).get("craft", []):
		var u := Landing._boat(s, cid, int(sq))
		if u >= 0:
			out.append(u)
	return out

func test_sea_rules(t) -> void:
	t.check(Landing.by_sea(3, 1, 2) and Landing.by_sea(4, 1, 2), "tech 3 and 4 sail")
	t.check(not Landing.by_sea(2, 1, 2) and not Landing.by_sea(1, 1, 2), "others do not")
	t.check(not Landing.by_sea(4, 1, 1), "same landmass: on foot")
	t.check(not Landing.by_sea(4, -1, 2) and not Landing.by_sea(4, 1, -1), "land not proven: left alone")
	for e in [[9, 0, "east"], [9, 9, "south-east"], [1, 9, "south"], [-8, 9, "south-west"], [-9, 2, "west"], [-9, -9, "north-west"],
			[0, -9, "north"], [6, -9, "north-east"]]:
		t.check(Landing.side(e[0], e[1]) == e[2], "%s is %s (%s)" % [e, e[2], Landing.side(e[0], e[1])])
	for i in Landing.DIRS.size():
		var d: Array = Landing.DIRS[i]
		t.check(Landing._dir_to(Vector2i(500, 500), 500 + int(d[0]) * 50, 500 + int(d[1]) * 50) == i, "side %d" % i)

func test_sea_who_comes(t) -> void:
	var w := _island(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	t.check(s.civ_war._reachable(s, cid, 0), "tech 3 reaches an island")
	c.tech = 4
	t.check(s.civ_war._reachable(s, cid, 0), "tech 4 too")
	c.tech = 2
	t.check(not s.civ_war._reachable(s, cid, 0), "tech 2 does not")
	TW._anger(s, cid)
	TW._go(t, s, s.tick + 4 * DAY)
	t.check(TW._state(s, cid) == -1 and not s.civ_war.has_state(), "and leaves no row")
	c.tech = 3
	var y: int = c.y
	var x: int = c.x
	c.x = posmod(_home.x + Defs.WORLD_W / 2, Defs.WORLD_W)
	t.check(not s.civ_war._reachable(s, cid, 0), "too far away")
	c.x = x
	c.y = y
	s.difficulty = Defs.Difficulty.PEACEFUL
	s.civ_war.difficulty = 0
	t.check(s.civ_war._host_size(s, cid, 0) == 0, "Peaceful sends nobody")

func test_sea_whole_trip(t) -> void:
	var w := _angry(t, St.MUSTER)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	var i: Dictionary = s.civ_war.host_info(cid)
	t.check(i.has("sea") and int(i.launch) - s.tick == DAY, "by sea, one day's warning: %s" % i)
	t.check(int(i.arrive) - int(i.launch) == int(i.sea.walk) + int(i.sea.sail) and int(i.sea.sail) > 0, "march and sail")
	var place: String = s.civ_war.sea.where(cid, _home)
	t.check(TW._news(s, "They come by sea") == 1 and TW._news(s, place) == 1, "the warning says by sea and where: %s" % place)
	t.check(TW._news(s, "leave by sea and they stay home") == 1, "so does the demand")
	t.check(s.world.gen.land_label(_home.x, _home.y) >= 0 and Landing._dry(s, i.sea.beach[0], i.sea.beach[1]) and s.world.gen.is_ocean(i.sea.start[0], i.sea.start[1]), "a dry beach, a start at sea")
	var n := int(i.soldiers)
	s.colony.stock[0] = maxi(int(s.colony.stock[0]), 60)
	t.check(TW._go(t, s, s.tick + 2 * DAY, cid, St.MARCH), "leaves")
	t.check(TW._news(s, "have set out by sea") == 1, "told")
	t.check(TW._go(t, s, s.tick + 8 * DAY, cid, St.HERE), "comes")
	t.check(_ph(s, cid) == Ph.IN and _boats(s, cid).size() == (n + 11) / 12, "%d soldiers in %d craft" % [n, _boats(s, cid).size()])
	t.check(int(s.civ_war.rows[cid].soldiers) == n and s.army.ships.riding.size() == n, "all aboard")
	t.check(TW._news(s, "are off your coast") == 1, "seen off the coast")
	t.check(_to(t, s, cid, Ph.ASHORE), "lands (phase %d)" % _ph(s, cid))
	t.check(TW._news(s, "have landed") == 1 and int(s.civ_war.rows[cid].soldiers) == n, "told, all there")
	t.check(_to(t, s, cid, Ph.BOARD), "goes back to the beach")
	var got := 0
	var loot: Array = s.civ_war.rows[cid].loot
	for k in range(1, loot.size(), 2):
		got += int(loot[k])
	t.check(got > 0 and TW._news(s, "goods and are leaving") == 1, "with %d goods" % got)
	t.check(_to(t, s, cid, Ph.OUT), "boards")
	t.check(s.army.ships.riding.size() == int(s.civ_war.rows[cid].soldiers) and TW._news(s, "had no craft") == 0, "everybody has a place")
	t.check(TW._go(t, s, s.tick + DAY, cid, St.HOME), "sails off")
	var r: Dictionary = s.civ_war.rows[cid]
	t.check(int(r.arrive_tick) - int(r.since) == s.civ_war.sea.trip(cid), "home takes %d ticks, the way here %d" % [int(r.arrive_tick) - int(r.since), s.civ_war.sea.trip(cid)])
	t.check(s.tick - int(r.since) <= 1 and s.civ_war._units(s, r).is_empty() and s.army.live == 0, "off the map, craft and all (%d there)" % s.army.live)
	t.check(int(r.soldiers) == n and int(r.lost) == 0, "nobody lost (%d of %d)" % [r.soldiers, n])
	TW._go(t, s, int(r.arrive_tick) - 60)
	var ad: int = c.ad          # (just before: over so many days the civ's adults grow old and die on their own)
	t.check(TW._state(s, cid) == St.HOME and TW._go(t, s, s.tick + 200, cid, St.REST), "gets home")
	t.check(c.away == 0 and absi(c.ad - ad - n * 1000) < 1000, "%d back to work (adults %d, then %d)" % [n, ad, c.ad])
	t.check(_q(s, cid).is_empty(), "trip forgotten: %s" % _q(s, cid))

## A host by sea comes for goods only, also where one on foot would come for the outpost or to break walls (war-l5).
func test_sea_no_siege(t) -> void:
	for how in ["outpost", "siege"]:
		var w := _island(t)
		var s = w[0]
		if s == null:
			return
		var cid: int = w[1]
		TS._hard(s)
		if how == "outpost":
			var b = null
			for off in [40, 30, 50, 60]:
				if b == null:
					b = TS._post(s, cid, off)
			t.check(b != null, "an outpost by the civ's town")
			if b == null:
				return
		TW._anger(s, cid)
		if how == "siege":   # (once the quarrel is on: before that nothing is remembered)
			t.check(TW._go(t, s, s.tick + 4 * DAY, cid, St.WAIT), "the quarrel is on")
			s.civ_war.siege.failed[cid * 8] = 1
		if not TW._go(t, s, s.tick + 16 * DAY, cid, St.MUSTER):
			t.check(false, "%s: never arms" % how)
			return
		var r: Dictionary = s.civ_war.rows[cid]
		var foot := r.duplicate(true)
		s.civ_war.siege.choose(s, s.civ_war, foot)
		t.check(int(foot.aim) == (CivWar.Aim.OUTPOST if how == "outpost" else CivWar.Aim.SIEGE), "%s: on foot they would (aim %d)" % [how, foot.aim])
		t.check(s.civ_war.sea.has(cid) and int(r.aim) == CivWar.Aim.DEMAND and Vector2i(int(r.tx), int(r.ty)) == s.colony.home, "%s: by sea for goods (aim %d)" % [how, r.aim])
		t.check(TW._news(s, "They come by sea") == 1 and TW._news(s, "They come to") == 0, "%s: the warning says so" % how)
		t.check(TW._go(t, s, s.tick + 3 * DAY, cid, St.MARCH), "%s: sails" % how)
		t.check(int(r.aim) == CivWar.Aim.RAID and Vector2i(int(r.tx), int(r.ty)) == s.colony.home, "%s: still for goods (aim %d)" % [how, r.aim])

## The two halves save side by side; goods no store has room for lie on the beach, not in the water; a new start clears both.
func test_sea_and_siege_save(t) -> void:
	var w := _angry(t, St.MARCH)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var war = s.civ_war
	war.siege.failed[cid * 8] = 1
	war.tolls[cid * 8 + 1] = [1, 2, 3]
	var d: Dictionary = war.to_dict()
	t.check(d.has("sea") and d.has("siege") and d.has("tolls"), "all three are saved: %s" % [d.keys()])
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "" and q.state_hash() == s.state_hash() \
		and q.civ_war.to_dict().hash() == d.hash(), "the same after a load")
	var r: Dictionary = war.rows[cid]
	var row: Dictionary = war.sea.rows[cid]
	var beach := Vector2i(int(row.bx), int(row.by))
	s.colony.deposit_goods(int(Defs.Res.LOGS), 1 << 20)
	var ground: int = s.colony.ground.units
	r.loot = [int(Defs.Res.LOGS), 25]
	row.ph = Ph.OUT
	t.check(war.sea.dry_spot(cid, Vector2i(int(row.sx), int(row.sy))) == beach, "the beach")
	war._drop_loot(s, r, 0, Vector2i(int(row.sx), int(row.sy)))
	var near := 0
	for ck in s.colony.ground.chunks:
		for k in s.colony.ground.chunks[ck]:
			var x: int = int(k) % Defs.WORLD_W
			var y: int = int(k) / Defs.WORLD_W
			if CivWar._dist(x, y, beach.x, beach.y) <= 8:
				near += 1
	t.check(r.loot == [] and s.colony.ground.units == ground + 25 and near > 0, "25 logs on the beach: %s, %d more, %d piles there" % [r.loot, s.colony.ground.units - ground, near])
	r.state = St.REST
	r.loot = [int(Defs.Res.FOOD), 5]
	war.on_restart(s, 0)
	t.check(r.loot == [] and not war.sea.has(cid), "a new start: %s" % [r.loot])

## The garrison of the civ's town wears the same faction as its host: it never boards, and nobody gives it up either.
func test_sea_leaves_the_garrison(t) -> void:
	var w := _angry(t, St.MARCH)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var fac: int = AD.Faction.CIV_FIRST + cid
	t.check(s.diplo.war(AD.player_faction(0), fac), "at war")
	var sid: int = s.civs.civs[cid].settlements[0]
	var c: Dictionary = s.civs.sets[sid]
	var n := int(s.civ_war.rows[cid].soldiers)
	var mine := TF._troops(s, 24, posmod(int(c.x) + int(c.r) + 12, Defs.WORLD_W), int(c.y))
	TF._steps(s, 60)
	TF._gone(s, mine)
	TF._steps(s, 60)
	t.check(s.town_fight.fighting(sid), "the town has a garrison")
	if not s.town_fight.fighting(sid):
		return
	var men := int(s.town_fight.rows[sid].men)
	t.check(men > 0 and int(s.civ_war.rows[cid].soldiers) == n, "%d defenders, %d in the host" % [men, n])
	s.civ_war.rows[cid].arrive_tick = s.tick + 30
	for i in 120:
		if TW._state(s, cid) == St.HERE:
			break
		s.step()
	t.check(_ph(s, cid) == Ph.IN and s.army.ships.riding.size() == n and int(s.civ_war.rows[cid].soldiers) == n, "only the host sails: %d of %d" % [s.army.ships.riding.size(), n])
	for ph in [Ph.ASHORE, Ph.BOARD, Ph.OUT]:
		var there := false
		for i in 60:
			s.town_fight.rows[sid].near = s.tick     # (somebody is still at the gates)
			there = _to(t, s, cid, ph, 600)
			if there:
				break
		t.check(there, "phase %d (is %d)" % [ph, _ph(s, cid)])
		if not there:
			return
		var stand := 0
		for sq in s.town_fight.rows[sid].squads:
			for u in s.army.squads.members[sq]:
				stand += 1
				if s.army.ships.riding.has(u) or s.civ_war._units(s, s.civ_war.rows[cid]).has(u):
					t.check(false, "defender %d counts as one of the host" % u)
					return
		t.check(stand == men and int(s.town_fight.rows[sid].men) == men, "phase %d: %d of %d defenders are there" % [ph, stand, men])
		TF._people(t, s, cid, "phase %d" % ph)
	t.check(TW._news(s, "had no craft") == 0, "nobody was given up")

func test_sea_sunk(t) -> void:
	var w := _angry(t, St.HERE)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	var n := int(s.civ_war.rows[cid].soldiers)
	var died: int = c.died
	for i in 60:
		s.step()
	var b := _boats(s, cid)
	var first: int = s.army.ships.cargo[b[0]].size()
	s.army._die(b[0], -1, "shot")
	for i in 60:
		s.step()
	t.check(c.died == died + first * 1000 and c.away == (n - first) * 1000, "%d drowned, counted once (%d)" % [first, (c.died - died) / 1000])
	t.check(TW._news(s, "was sunk. %d soldiers died" % first) == 1, "told: %s" % [s.players[0].trade.news.slice(-2)])
	for u in _boats(s, cid):
		s.army._die(u, -1, "shot")
	for i in 60:
		s.step()
	t.check(c.died == died + n * 1000 and c.away == 0 and TW._state(s, cid) == St.REST, "all %d lost" % n)
	t.check(TW._news(s, "None of the %d soldiers" % n) == 1 and s.army.live == 0 and _q(s, cid).is_empty(), "over")

func test_sea_stranded(t) -> void:
	for peace in [false, true]:
		var w := _angry(t, St.HERE)
		var s = w[0]
		if s == null:
			return
		var cid: int = w[1]
		var c = s.civs.life.civ[cid]
		var n := int(s.civ_war.rows[cid].soldiers)
		var died: int = c.died
		if not _to(t, s, cid, Ph.ASHORE):
			t.check(false, "never ashore")
			return
		for u in _boats(s, cid):
			s.army._die(u, -1, "shot")
		for i in 60:
			s.step()
		t.check(TW._news(s, "have no way home now") == 1 and c.died == died, "told, nobody died")
		if peace:
			s.civ_war.on_peace(cid, 0)
		TW._go(t, s, s.tick + DAY, cid, St.HOME if peace else St.REST)
		if peace:
			t.check(TW._state(s, cid) == St.HOME and int(s.civ_war.rows[cid].soldiers) == n and c.died == died, "peace: their people fetch all %d" % n)
		else:
			t.check(TW._state(s, cid) == St.REST and c.died - died >= n * 1000 and c.died - died < n * 1000 + 1000 and c.away == 0,
				"war: they give up, %d gone once (%d of a thousand each, away %d, state %d)" % [n, c.died - died, c.away, TW._state(s, cid)])   # (others die of old age in that time)
			t.check(TW._news(s, "had no craft to go home in and gave up") == 1 and TW._news(s, "None of the") == 1, "told")
		t.check(s.army.live == 0, "nobody left on the map")

func test_sea_peace_on_the_water(t) -> void:
	var w := _angry(t, St.HERE)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var n := int(s.civ_war.rows[cid].soldiers)
	for i in 90:
		s.step()
	s.civ_war.on_peace(cid, 0)
	t.check(_to(t, s, cid, Ph.OUT, 60), "turns round (phase %d)" % _ph(s, cid))
	t.check(TW._news(s, "have turned round: the quarrel is over") == 1 and TW._news(s, "have landed") == 0, "told")
	t.check(TW._go(t, s, s.tick + DAY, cid, St.HOME) and int(s.civ_war.rows[cid].soldiers) == n, "and sails home with all %d" % n)

func test_sea_peace_on_the_way(t) -> void:
	var w := _angry(t, St.MARCH)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var from: int = s.tick
	TW._go(t, s, s.tick + 1500)
	s.civ_war.on_peace(cid, 0)
	TW._go(t, s, s.tick + 30)
	var r: Dictionary = s.civ_war.rows[cid]
	t.check(int(r.state) == St.HOME and int(r.arrive_tick) - s.tick == s.tick - from and s.army.live == 0, "as far back as it came")

func test_sea_save_load(t) -> void:
	var w := _angry(t, St.MUSTER, true)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var dig := 0
	for stop in ["arming", "sailing", "in", "ashore", "board", "out"]:
		match stop:
			"sailing": TW._go(t, s, s.tick + 2 * DAY, cid, St.MARCH)
			"in":
				s.civ_war.rows[cid].arrive_tick = s.tick + 60
				TW._go(t, s, s.tick + 90, cid, St.HERE)
				for i in 100:
					s.step()
			"ashore": _to(t, s, cid, Ph.ASHORE)
			"board": _to(t, s, cid, Ph.BOARD)
			"out": _to(t, s, cid, Ph.OUT)
		var q = Sim.new()
		t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads (%s)" % stop)
		t.check(q.civ_war.canonical() == s.civ_war.canonical() and not q.civ_war.sea.rows.is_empty(), "same trip (%s, phase %d)" % [stop, _ph(s, cid)])
		t.check(q.state_hash() == s.state_hash(), "same hash (%s)" % stop)
		for i in 300:
			s.step()
			q.step()
			if i % 50 == 49 and s.state_hash() != q.state_hash():
				t.check(false, "apart %d ticks after a load (%s)" % [i + 1, stop])
				return
		dig = (dig * 31 + s.state_hash()) & 0x7fffffffffff
	print("SAY seawar digest %d" % dig)
	var l := Landing.new()          # a damaged save: the row is left out
	for bad: Array in [["ph", 99], ["ph", -1], ["lane", [Landing.SHIFTS.size()]], ["lane", [-1]], ["pts", [1, 2, 3]], ["ph", Ph.TRIP]]:
		var o := _row()
		o.merge({"cid": cid, "ph": Ph.IN, "pts": [1, 2, 3, 4], "craft": [5], "lane": [0]}, true)
		o[bad[0]] = bad[1]
		l.from_dict([o], s.civ_war.rows)
		t.check(l.rows.has(cid) == (bad[0] == "ph" and int(bad[1]) == Ph.TRIP), "a row with %s" % [bad])

## What the civ finds after all its scans.
static func _look(s, r: Dictionary, c, h: Vector2i) -> Vector2i:
	var at := Vector2i(-2, -2)
	for i in Landing.DIRS.size() + 1:
		s.civ_war.sea._looked = -1
		at = s.civ_war.sea.landing(s, r, c, h, s.tick)
		if at.x != -2:
			break
	return at

func test_sea_no_way_in(t) -> void:
	var w := _island(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	var land = s.civ_war.sea
	var r := {"cid": cid, "pid": 0, "aim": CivWar.Aim.DEMAND}
	var dry := Vector2i(-1, -1)       # a town far from any sea
	for j in range(8, Defs.WORLD_H / 64 - 8):
		for i in Defs.WORLD_W / 64:
			if dry.x < 0 and s.world.gen.land_label(i * 64, j * 64) >= 0 and s.world.gen.coast_dist(i * 64, j * 64, 7) < 0:
				dry = Vector2i(i * 64, j * 64)
	t.check(dry.x >= 0, "a town inland")
	t.check(_look(s, r, c, dry) == Vector2i(-1, -1), "no beach, no trip")
	t.check(TW._news(s, "there is no beach near your town") == 1 and not land.has(cid), "one line why")
	t.check(_look(s, r, c, dry) == Vector2i(-1, -1) and TW._news(s, "there is no beach near your town") == 1, "said once")
	land.rows.clear()
	var q := _row()
	q.ph = Ph.SEEK
	q.next = Landing.DIRS.size()
	q.men = 1
	land.rows[cid] = q
	land._looked = -1
	t.check(land.landing(s, r, c, _home, s.tick) == Vector2i(-1, -1) and TW._news(s, "no open water leads to a beach") == 1, "a beach without a way in")

## A river the soldiers can swim on one breath is no hindrance, a wider one is.
func test_sea_wide_river(t) -> void:
	var w := _island(t)
	var s = w[0]
	if s == null:
		return
	var d := []
	for e in Landing.DIRS:
		if d.is_empty() and int(e[0]) * int(e[1]) == 0 and not s.civ_war.sea._beach(s, _home, e).is_empty():
			d = e
	t.check(not d.is_empty(), "a straight side with a beach")
	if d.is_empty():
		return
	var b: Array = s.civ_war.sea._beach(s, _home, d)
	for wide in [Landing.WADE_MAX, Landing.WADE_MAX + 1]:
		for at in 4:                       # wherever it lies between two looks
			var q = _island(t)[0]
			for k in range(10, 30):
				var on: bool = k >= 14 + at and k < 14 + at + wide
				q.world.set_tile(posmod(_home.x + int(d[0]) / 4 * k, Defs.WORLD_W), _home.y + int(d[1]) / 4 * k, Defs.Terrain.WATER if on else Defs.Terrain.GRASS)
			var got: Array = q.civ_war.sea._beach(q, _home, d)
			t.check(got == b if wide == Landing.WADE_MAX else got.is_empty(), "%d wide at %d: %s" % [wide, at, got])

func test_sea_one_search_a_tick(t) -> void:
	var w := _island(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var c = s.civs.life.civ[cid]
	var war = s.civ_war
	var r := {"cid": cid, "pid": 0}
	war.rows[99] = {"state": St.HERE}
	t.check(war.sea.landing(s, r, c, _home, s.tick) == Vector2i(-2, -2) and war.sea.rows.is_empty() and war.sea._looked == -1, "none while a fight is on")
	war.rows.erase(99)
	var at := Vector2i(-2, -2)
	var tk: int = s.tick
	var looks := 0
	while at.x == -2 and looks < 20:
		at = war.sea.landing(s, r, c, _home, tk)
		looks += 1
		t.check(war.sea.landing(s, r, c, _home, tk) == Vector2i(-2, -2), "one a tick")
		if war.sea.has(cid):
			break
		tk += 300
	t.check(at.x >= 0 and war.sea.has(cid), "found after %d looks" % looks)

# --- Who is looked at, and whose turn it is ------------------------------------------------------

## The side civ c looks at as number i.
static func _nth(c, h: Vector2i, i: int) -> Array:
	return Landing.DIRS[posmod(Landing._dir_to(h, c.x, c.y) + ((i + 1) / 2 if i % 2 == 1 else -(i / 2)), Landing.DIRS.size())]

## Water across the walk on this side of the town, too wide to swim: no beach there.
static func _moat(s, h: Vector2i, d: Array) -> void:
	for k in range(14, 21):
		s.world.set_tile(posmod(h.x + int(d[0]) * k / 4, Defs.WORLD_W), h.y + int(d[1]) * k / 4, Defs.Terrain.WATER)

## The last side in the civ's order with a beach and a way in (-1 = none).
static func _last_way(s, c, h: Vector2i) -> int:
	var l := Landing.new()
	for i in range(Landing.DIRS.size() - 1, -1, -1):
		var b: Array = l._beach(s, h, _nth(c, h, i))
		if not b.is_empty() and l._route(s, _row(), b, _nth(c, h, i)):
			return i
	return -1

## [sim, civ id, slow, none]: two players across the sea from the civ, at war with it. Round the town of player `slow` only a
## late side has a beach (it takes several scans to find), round the town of player `none` no side has.
static func _two(t, slow: int) -> Array:
	var w := _island(t)
	var s = w[0]
	if s == null:
		return [null]
	var c = s.civs.life.civ[w[1]]
	var g = s.world.gen
	var own: int = g.land_label(posmod(c.x, Defs.WORLD_W), c.y)
	var a := Vector2i(-1, -1)
	var b := Vector2i(-1, -1)
	for ring in 14:
		for j in range(-ring, ring + 1):
			for i in range(-ring, ring + 1):
				if maxi(absi(i), absi(j)) != ring or (a.x >= 0 and b.x >= 0):
					continue
				var p := Vector2i(posmod(_home.x + i * 64, Defs.WORLD_W), _home.y + j * 64)
				if p.y < 300 or p.y > Defs.WORLD_H - 300 or CivWar._dist(c.x, c.y, p.x, p.y) > CivWar.REACH_TILES:
					continue
				var lab: int = g.land_label(p.x, p.y)
				if lab < 0 or lab == own or not Landing._dry(s, p.x, p.y):
					continue
				if a.x < 0 and g.coast_dist(p.x, p.y, 4) >= 0 and _last_way(s, c, p) > Landing.SIDES_A_SCAN:
					a = p
				elif b.x < 0 and CivWar._dist(_home.x, _home.y, p.x, p.y) >= 64:
					b = p
	t.check(a.x >= 0 and b.x >= 0, "two towns across the sea: %s %s" % [a, b])
	if a.x < 0 or b.x < 0:
		return [null]
	var pl = s.add_player("Sam", "Free Folk", 1, b)
	t.check(pl != null, "a second player")
	if pl == null:
		return [null]
	for i in Landing.DIRS.size():
		_moat(s, b, _nth(c, b, i))
	var late := _last_way(s, c, a)
	for i in Landing.DIRS.size():
		if i != late:
			_moat(s, a, _nth(c, a, i))
	t.check(late > Landing.SIDES_A_SCAN and _last_way(s, c, a) == late and _last_way(s, c, b) == -1, "one side (%d) and none" % late)
	s.players[slow].colony.home = a
	s.players[1 - slow].colony.home = b
	s.tick += 2 * Raids.PROTECTION_TICKS + 5 * DAY
	s.civs.advance_to(s.tick, s.colony)
	for p in s.players:
		s.raids.set_colony(p.pid, p.colony.home.x, p.colony.home.y, 100, 0, 0, false)
		for k in s.civs.civ_ids():
			p.trade.meet(s, k, "test")
	s.raids._next_event = 1 << 50
	TW._rich(s, w[1])
	c.tech = 3
	for pid in 2:
		_war(s, w[1], pid)
		t.check(s.civ_war._reachable(s, w[1], pid) and s.civ_war._host_size(s, w[1], pid) > 0, "player %d can be attacked" % pid)
	return [s, w[1], slow, 1 - slow]

static func _war(s, cid: int, pid: int, on := 1) -> void:
	s.diplo.opened |= 1 << pid
	var w: Array = s.diplo._row(s, cid, pid)
	w[Diplo.WAR] = on
	w[Diplo.WARN] = 0
	s.diplo._after(s, s.tick)

## A second civ beside the first, as angry at player pid.
static func _other_civ(t, s, cid: int, pid: int) -> int:
	var c = s.civs.life.civ[cid]
	for k in s.civs.civ_ids():
		if k == cid or not s.civs.life.alive(k):
			continue
		var o = s.civs.life.civ[k]
		o.x = c.x
		o.y = c.y
		o.tech = 3
		TW._rich(s, k)
		_war(s, k, pid)
		if s.civ_war._reachable(s, k, pid) and s.civ_war._host_size(s, k, pid) > 0:
			return k
		_war(s, k, pid, 0)
	t.check(false, "a second civ")
	return -1

static func _scan(s) -> void:
	s.tick += CivWar.SCAN_TICKS
	s.civ_war.step(s)

## Scans until civ cid arms (-1 = not in n scans).
static func _arms(s, cid: int, n: int) -> int:
	for i in n:
		_scan(s)
		if TW._state(s, cid) == St.MUSTER:
			return i + 1
	return -1

const SEARCH := 16 / Landing.SIDES_A_SCAN + 16      # scans one whole search can take: the looks, and a way in tried on every side

## Two players at war with one civ, both only to be reached by sea: the one with a beach is attacked, whoever is first.
func test_sea_two_players(t) -> void:
	for slow in 2:
		var w := _two(t, slow)
		var s = w[0]
		if s == null:
			return
		var cid: int = w[1]
		# (player 0 is looked at first; when his town has no beach the civ rests, then it is the other's turn)
		var n := _arms(s, cid, SEARCH if slow == 0 else 2 * SEARCH + CivWar.REST_DAYS * DAY / CivWar.SCAN_TICKS + 2)
		print("SAY the slow beach is player %d's: found after %d scans" % [slow, n])
		t.check(n > 1, "attacked after %d scans" % n)
		t.check(n > 0 and int(s.civ_war.rows[cid].pid) == slow and s.civ_war.sea.has(cid), "the one with a beach")
		t.check(TW._news(s, "there is no beach near your town", 1 - slow) == slow, "the other is told once if they looked")
	# nobody has a beach: they look at both in turn, and each is told once however often it comes round
	var v := _two(t, 1)
	var z = v[0]
	if z == null:
		return
	var c = z.civs.life.civ[v[1]]
	for i in Landing.DIRS.size():
		_moat(z, z.players[1].colony.home, _nth(c, z.players[1].colony.home, i))
	t.check(_arms(z, v[1], 5 * (CivWar.REST_DAYS * DAY / CivWar.SCAN_TICKS + SEARCH)) == -1, "nobody to attack")
	t.check(TW._news(z, "there is no beach near your town", 0) == 1 and TW._news(z, "there is no beach near your town", 1) == 1, "each told once")

## A player who left, made peace or is out of reach does not hold the search.
func test_sea_search_moves_on(t) -> void:
	var w := _two(t, 0)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	var h: Vector2i = s.players[0].colony.home
	for why in ["left", "peace", "far"]:
		s.civ_war.rows.clear()
		s.civ_war.sea.rows.clear()
		_scan(s)
		t.check(s.civ_war.sea.seeking(cid, 0), "looks round the first town")
		match why:
			"left": s.players[0].present = false
			"peace": _war(s, cid, 0, 0)
			"far":
				s.players[0].colony.home = Vector2i(posmod(s.civs.life.civ[cid].x + Defs.WORLD_W / 2, Defs.WORLD_W), h.y)
				t.check(not s.civ_war._reachable(s, cid, 0), "out of reach")
		_scan(s)
		t.check(s.civ_war.sea.seeking(cid, 1) and int(s.civ_war.rows[cid].pid) == 1, "the next player's turn (%s)" % why)
		s.players[0].present = true
		s.players[0].colony.home = h
		_war(s, cid, 0)

## Two civs that look at the same time both get there, also when the first never comes to an end.
func test_sea_two_civs(t) -> void:
	var w := _two(t, 0)
	var s = w[0]
	if s == null:
		return
	var a: int = w[1]
	_war(s, a, 1, 0)
	var b := _other_civ(t, s, a, 0)
	if b < 0:
		return
	var done := {}
	for i in 2 * SEARCH:
		_scan(s)
		for k in [a, b]:
			if TW._state(s, k) == St.MUSTER and not done.has(k):
				done[k] = i + 1
	print("SAY two civs armed after %s scans" % [done])
	t.check(done.size() == 2 and s.civ_war.sea.has(a) and s.civ_war.sea.has(b), "both found the beach: %s" % [done])
	for stuck in [a, b]:
		s.civ_war.rows.clear()
		s.civ_war.sea.rows.clear()
		var other: int = b if stuck == a else a
		var n := -1
		for i in 2 * SEARCH:
			_scan(s)
			if s.civ_war.sea.seeking(stuck, 0):
				s.civ_war.sea.rows[stuck].next = 0
			if TW._state(s, other) == St.MUSTER:
				n = i + 1
				break
		t.check(n > 0 and TW._state(s, stuck) == St.WAIT, "civ %d finds it after %d scans while %d keeps looking" % [other, n, stuck])

## Saved half way through two searches: the loaded world goes on with the same civ, the same town and the same side.
func test_sea_search_save_load(t) -> void:
	var w := _two(t, 0)
	var s = w[0]
	if s == null:
		return
	var a: int = w[1]
	var b := _other_civ(t, s, a, 0)
	if b < 0:
		return
	for i in 3:
		_scan(s)
	t.check(s.civ_war.sea.seeking(a, 0) and s.civ_war.sea.seeking(b, 0), "both are looking")
	var q = Sim.new()
	t.check(SaveSystem.from_json(SaveSystem.to_json(s, 1), q) == "", "loads")
	q.civs.life.civ[b].x = s.civs.life.civ[b].x      # (where a town stands comes from the world, not from the save)
	q.civs.life.civ[b].y = s.civs.life.civ[b].y
	t.check(q.civ_war.canonical() == s.civ_war.canonical() and q.state_hash() == s.state_hash(), "same search, same hash")
	var dig := 0
	for i in 2 * SEARCH:
		_scan(s)
		_scan(q)
		if s.state_hash() != q.state_hash():
			t.check(false, "apart %d scans after a load" % (i + 1))
			return
		dig = (dig * 31 + s.state_hash()) & 0x7fffffffffff
	print("SAY seasearch digest %d" % dig)
	t.check(s.civ_war.sea.has(a) and s.civ_war.sea.has(b), "and both found the beach")

## The far part, for seas of every width round the civ's town: on foot to the first ocean on the line, then by craft.
## (The town of the other tests lies across a bay: its crossing is only two tiles long before the craft are seen.)
func test_sea_march_then_sail(t) -> void:
	var w := _island(t)
	var s = w[0]
	if s == null:
		return
	var g = s.world.gen
	var c = s.civs.life.civ[w[1]]
	var seen := 0
	var longest := 0
	for d in Landing.DIRS:
		for far in [2000, 1200, 600]:
			var p := Vector2i(posmod(c.x + d[0] * far / 4, Defs.WORLD_W), c.y + d[1] * far / 4)
			if p.y < 8 or p.y >= Defs.WORLD_H - 8 or not g.is_ocean(p.x, p.y):
				continue
			var q := _row()
			q.sx = p.x
			q.sy = p.y
			s.civ_war.sea._legs(s, q, c)
			seen += 1
			var n := maxi(absi(Defs.wrap_dx(p.x, c.x)), absi(p.y - c.y))
			var on_foot := int(q.walk) / Raids.MARCH_TICKS_PER_TILE
			var by_craft := int(q.sail) / Landing.SAIL_TICKS_PER_TILE
			longest = maxi(longest, by_craft)
			t.check(on_foot + by_craft == n, "every tile once: %d + %d of %d" % [on_foot, by_craft, n])
			t.check(by_craft == 0 or g.is_ocean(int(q.cx), int(q.cy)), "they get into the craft at sea: %d, %d" % [q.cx, q.cy])
			for i in range(0, on_foot, 8):
				if g.is_ocean(posmod(c.x + Defs.wrap_dx(p.x, c.x) * i / n, Defs.WORLD_W), c.y + (p.y - c.y) * i / n):
					t.check(false, "they walk on the sea on the way to %s" % p)
					break
	print("SAY far crossings %d, the longest %d tiles by craft" % [seen, longest])
	t.check(seen >= 3 and longest >= 200, "%d crossings, the longest %d tiles" % [seen, longest])

func test_sea_not_in_other_worlds(t) -> void:
	var w := TW._world(t)
	var s = w[0]
	if s == null:
		return
	var cid: int = w[1]
	TW._anger(s, cid)
	t.check(TW._go(t, s, s.tick + 3 * DAY, cid, St.MUSTER), "arms")
	t.check(not s.civ_war.to_dict().has("sea") and not s.civ_war.canonical().has("sea") and not s.civ_war.host_info(cid).has("sea"), "on foot: no key, not hashed")
	t.check(s.civ_war.sea._looked == -1, "and no route search")
	var l := Landing.new()
	l.from_dict([{"cid": 5, "ph": Ph.IN}, 7, {"cid": cid, "ph": Ph.IN, "pts": [1, 2, 3]}], {cid: {}})
	t.check(l.rows.is_empty(), "a broken save is dropped")
	l.from_dict(null, {})
	t.check(l.rows.is_empty(), "so is none")
