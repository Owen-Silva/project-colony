extends RefCounted
## v0.2.3 outposts core (sim/outposts.gd; research/outposts-design.md rules 1-10 and the API contract): placement
## errors, first come wins, own claims touch but never overlap, the cap (+1 per era), claim_owner / land_owner inside,
## outside and across the world wrap, allowed_in_claim and the claim rule in Colony.placement_error, the store, the
## removal guard, a save/load round trip, and a world without outposts hashing as before (the XPLAT fixtures are the
## byte-exact proof of that; here: the queries leave the state and its canonical text untouched).

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Tech = preload("res://sim/tech.gd")
const Outp = preload("res://sim/outposts.gd")

const SEED := 424242
const SEED_B := 9917
const R := Defs.OUTPOST_R

# --- Helpers ---------------------------------------------------------------------------------------------------------

## A fresh single-player world with Logistics (the outpost's lock, Owen 12-16) and Boatbuilding (docks) researched.
static func _sim(seed := SEED):
	var s = Sim.new()
	s.new_game(seed)
	s.colony.tech.done["logistics"] = true
	s.colony.tech.done["boatbuilding"] = true
	return s

## An outpost row added straight to the colony (no placement checks): a blueprint. Top-left (x, y), centre (x+1, y+1).
static func _put(c, x: int, y: int, kind := "outpost") -> Dictionary:
	var b: Dictionary = c._new_building(kind, x, y)
	c._add_building(b)
	return b

## A row well away from the home square (north or south of it), so claims there never touch home land.
static func _row(c) -> int:
	var y: int = c.home.y + Defs.COLONY_RADIUS + R + 20
	if y + R + 4 >= Defs.WORLD_H:
		y = c.home.y - Defs.COLONY_RADIUS - R - 20
	return y

## A 2-player world (player 1 = "Sam", the Free Folk). [] on failure.
static func _duo(t):
	var s = _sim(SEED_B)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null and s.players.size() == 2, "a second player landed")
	if p == null:
		return null
	p.colony.tech.done["logistics"] = true
	p.colony.tech.done["boatbuilding"] = true
	return s

static func _far_from_homes(s, q: Vector2i, gap: int) -> bool:
	for p in s.players:
		if p.colony != null and Defs.tile_dist(q, p.colony.home) <= gap:
			return false
	return true

## A site (top-left) at least `gap` tiles from every home, with no AI civ territory within R + 60 tiles of it on a
## coarse grid; scanned in a fixed order. Vector2i(-1, -1) when none.
static func _open_site(s, gap: int) -> Vector2i:
	var h: Vector2i = s.players[0].colony.home
	for dy in [0, 120, -120, 240, -240]:
		var y: int = h.y + dy
		if y - R - 70 < 0 or y + R + 70 >= Defs.WORLD_H:
			continue
		for step in range(1, 24):
			var q := Vector2i(posmod(h.x + step * 50, Defs.WORLD_W), y)
			if not _far_from_homes(s, q, gap):
				continue
			var clear := true
			if s.civs != null:
				for oy in range(-R - 60, R + 61, 6):
					for ox in range(-R - 60, R + 61, 6):
						if s.civs.owner_at(posmod(q.x + ox, Defs.WORLD_W), q.y + oy) >= 0:
							clear = false
							break
					if not clear:
						break
			if clear:
				return q
	return Vector2i(-1, -1)

# --- Placement ---------------------------------------------------------------------------------------------------------

func test_outpost_row(t) -> void:
	t.check(Defs.has_kind("outpost"), "defs knows the outpost")
	var d: Dictionary = Defs.bdef("outpost")
	t.check(d.size == Vector2i(2, 2), "2x2: %s" % d.size)
	var cost: Array = d.cost
	t.check(int(cost[Defs.Res.LOGS]) == 40 and int(cost[Defs.Res.STONE]) == 20, "costs 40 wood + 20 stone: %s" % str(cost))
	t.check(int(d.cap) == 4, "4 porter slots")
	t.check(int(d.build) == int(Defs.bdef("woodcutter").build), "builds like a woodcutter")
	t.check(String(d.tech) == "logistics", "locked by Logistics (Owen 12-16), before Boatbuilding")
	t.check(Defs.OUTPOST_R == 42 and Defs.OUTPOST_MAX == 3 and Defs.OUTPOST_STORE == 200, "constants 42 / 3 / 200")
	t.check(Outp.KIND == "outpost", "KIND")

func test_placement_errors(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var c = s.colony
	var y := _row(c)
	var x: int = c.home.x
	# Locked until Logistics (Owen 12-16).
	t.check(Outp.outpost_error(null, c, x, y) == "locked: research Logistics first",
		"locked: %s" % Outp.outpost_error(null, c, x, y))
	t.check(c.placement_error("outpost", x, y).begins_with("locked"), "Colony.placement_error passes the lock on")
	c.tech.done["logistics"] = true
	t.check(Outp.outpost_error(null, c, x, y) == "", "a bare site beyond home is fine: %s" % Outp.outpost_error(null, c, x, y))
	# Home square.
	t.check(Outp.outpost_error(null, c, c.home.x + 10, c.home.y) == Outp.E_HOME, "inside home: %s" % Outp.outpost_error(null, c, c.home.x + 10, c.home.y))
	t.check(Outp.outpost_error(null, c, c.home.x + Defs.COLONY_RADIUS, c.home.y) == Outp.E_HOME, "straddling the home edge")
	t.check(Outp.outpost_error(null, c, c.home.x + Defs.COLONY_RADIUS + 1, c.home.y) == "", "just outside home: %s" % Outp.outpost_error(null, c, c.home.x + Defs.COLONY_RADIUS + 1, c.home.y))
	# Unexplored (with the sim): a far site, then revealed.
	var far := Vector2i(posmod(c.home.x + 600, Defs.WORLD_W), y)
	var ex = s.player(0).explore
	if not ex.is_explored(far.x, far.y):
		t.check(Outp.outpost_error(s, c, far.x, far.y) == Outp.E_UNEXPLORED, "unexplored: %s" % Outp.outpost_error(s, c, far.x, far.y))
	ex.reveal_disc(s.world, far.x, far.y, 6)
	t.check(Outp.outpost_error(s, c, far.x, far.y) != Outp.E_UNEXPLORED, "revealed: %s" % Outp.outpost_error(s, c, far.x, far.y))

func test_own_claims_touch_not_overlap(t) -> void:
	var s = _sim()
	var c = s.colony
	var y := _row(c)
	var x0: int = c.home.x - 150
	_put(c, x0, y)
	t.check(Outp.outpost_error(null, c, x0 + 2 * R, y) == Outp.E_OVERLAP_OWN, "centres 2R apart overlap: %s" % Outp.outpost_error(null, c, x0 + 2 * R, y))
	t.check(Outp.outpost_error(null, c, x0 + 30, y + 30) == Outp.E_OVERLAP_OWN, "diagonal overlap")
	t.check(Outp.outpost_error(null, c, x0 + 2 * R + 1, y) == "", "centres 2R+1 apart only touch: %s" % Outp.outpost_error(null, c, x0 + 2 * R + 1, y))
	# Across the world wrap: an outpost whose centre is x = 0, a new one at x = 2R - 1 (top-left) -> centre 2R.
	var s2 = _sim()
	var c2 = s2.colony
	var y2 := _row(c2)
	var hx: int = c2.home.x
	if absi(Defs.wrap_dx(0, hx)) > Defs.COLONY_RADIUS + 3 * R + 10:
		_put(c2, Defs.WORLD_W - 1, y2)
		t.check(Outp.outpost_error(null, c2, 2 * R - 2, y2) == Outp.E_OVERLAP_OWN, "overlap across the seam")
		t.check(Outp.outpost_error(null, c2, 2 * R, y2) == "", "touching across the seam: %s" % Outp.outpost_error(null, c2, 2 * R, y2))
		t.check(Outp.outpost_error(null, c2, Defs.WORLD_W - 2 * R - 2, y2) == "", "touching west across the seam")
		t.check(Outp.outpost_error(null, c2, Defs.WORLD_W - 2 * R, y2) == Outp.E_OVERLAP_OWN, "overlap west of the seam")

func test_cap(t) -> void:
	var s = _sim()
	var c = s.colony
	var y := _row(c)
	var x0: int = c.home.x - 300
	for i in 3:
		t.check(Outp.outpost_error(null, c, x0 + i * 100, y) == "", "outpost %d fits" % i)
		_put(c, x0 + i * 100, y)   # blueprints count
	t.check(Outp.claims_of(c).size() == 3, "3 claims (blueprints)")
	var e: String = Outp.outpost_error(null, c, x0 + 300, y)
	t.check(e == "the colony already has 3 outposts (the most for now)", "cap at era 0: %s" % e)
	c.tech.done[Tech.ERA_1_NODES[0]] = true
	t.check(int(c.tech.era()) == 1, "era 1")
	t.check(Outp.outpost_error(null, c, x0 + 300, y) == "", "+1 in the next era: %s" % Outp.outpost_error(null, c, x0 + 300, y))

func test_first_come_wins(t) -> void:
	var s = _duo(t)
	if s == null:
		return
	var c0 = s.players[0].colony
	var c1 = s.players[1].colony
	var q := _open_site(s, Defs.COLONY_RADIUS + 3 * R + 20)
	t.check(q.x >= 0, "an open site for the test")
	if q.x < 0:
		return
	s.players[0].explore.reveal_disc(s.world, q.x, q.y, 140)
	t.check(Outp.outpost_error(s, c0, q.x, q.y) == "", "open for player 0 first: %s" % Outp.outpost_error(s, c0, q.x, q.y))
	var b1 := _put(c1, q.x, q.y)   # player 1's blueprint goes down first
	t.check(Outp.claim_owner(s, q + Vector2i(1, 1)) == 1, "the blueprint already claims")
	t.check(Outp.outpost_error(s, c0, q.x, q.y) == "that land belongs to the Free Folk", "inside their claim: %s" % Outp.outpost_error(s, c0, q.x, q.y))
	t.check(Outp.outpost_error(s, c0, q.x + R + 10, q.y) == Outp.E_OVERLAP_OTHER, "overlapping their claim: %s" % Outp.outpost_error(s, c0, q.x + R + 10, q.y))
	t.check(Outp.outpost_error(s, c0, q.x + 2 * R + 1, q.y) == "", "touching their claim: %s" % Outp.outpost_error(s, c0, q.x + 2 * R + 1, q.y))
	t.check(s.land_owner(q.x + 20, q.y) == 1, "Sim.land_owner sees the claim")
	t.check(s._land_error(q.x + 20, q.y, Vector2i(2, 2)) == "that land belongs to the Free Folk", "Sim._land_error refuses their claim")
	# Another player's home square: an outpost claim may not reach into it.
	var h1: Vector2i = c1.home
	var hx: int = h1.x + Defs.COLONY_RADIUS + R - 1
	s.players[0].explore.reveal_disc(s.world, hx, h1.y, 8)
	s.players[0].explore.reveal_disc(s.world, h1.x, h1.y, 4)
	var eh: String = Outp.outpost_error(s, c0, hx, h1.y)
	t.check(eh == Outp.E_OVERLAP_OTHER or eh.begins_with("belongs to"), "claim reaching their home square: %s" % eh)
	t.check(Outp.outpost_error(s, c0, h1.x, h1.y) == "that land belongs to the Free Folk", "their home square")
	# Cancelling the blueprint frees the land.
	t.check(c1.cancel(int(b1.id)), "player 1 cancels the blueprint")
	t.check(Outp.claim_owner(s, q + Vector2i(1, 1)) == -1, "claim gone")
	t.check(Outp.outpost_error(s, c0, q.x, q.y) == "", "free again: %s" % Outp.outpost_error(s, c0, q.x, q.y))

# --- Claims ------------------------------------------------------------------------------------------------------------

func test_claim_lookup(t) -> void:
	var s = _sim()
	var c = s.colony
	var y := _row(c)
	var x0: int = c.home.x + 200
	var b := _put(c, x0, y)
	var cc := Vector2i(posmod(x0 + 1, Defs.WORLD_W), y + 1)
	var cl: Array = Outp.claims(s)
	t.check(cl.size() == 1, "one claim")
	if cl.size() == 1:
		var e: Dictionary = cl[0]
		t.check(int(e.pid) == 0 and int(e.bid) == int(b.id) and e.c == cc and int(e.r) == R and not bool(e.done), "entry %s" % str(e))
	t.check(Outp.claim_owner(s, cc) == 0 and Outp.outpost_at(c, cc) == int(b.id), "centre")
	t.check(Outp.claim_owner(s, cc + Vector2i(R, 0)) == 0, "edge east (dx = R)")
	t.check(Outp.claim_owner(s, cc + Vector2i(R + 1, 0)) == -1, "past the edge east")
	t.check(Outp.claim_owner(s, cc + Vector2i(0, -R)) == 0 and Outp.claim_owner(s, cc + Vector2i(0, -R - 1)) == -1, "north edge")
	t.check(Outp.claim_owner(s, cc + Vector2i(30, 29)) == 0, "30,29 inside (1741 <= 1764)")
	t.check(Outp.claim_owner(s, cc + Vector2i(30, 30)) == -1, "30,30 outside (1800 > 1764)")
	t.check(Outp.outpost_at(c, cc + Vector2i(R + 1, 0)) == -1, "outpost_at outside")
	t.check(s.land_owner(cc.x + 10, cc.y) == 0 and Outp.land_owner(s, cc + Vector2i(10, 0)) == 0, "land_owner in the claim")
	t.check(s.land_owner(cc.x + R + 5, cc.y) == -1, "land_owner outside")
	t.check(s.land_owner(c.home.x, c.home.y) == 0, "land_owner at home unchanged")
	t.check(Outp.in_land(c, cc) and Outp.in_land(c, c.home) and not Outp.in_land(c, cc + Vector2i(R + 1, 0)), "in_land")
	c.complete(b)
	t.check(bool(Outp.claims_of(c)[0].done), "done after complete")
	# Across the world wrap.
	var s2 = _sim()
	var c2 = s2.colony
	var y2 := _row(c2)
	var b2 := _put(c2, Defs.WORLD_W - 1, y2)   # centre x = 0
	var cy := y2 + 1
	t.check(Outp.claims_of(c2)[0].c == Vector2i(0, cy), "centre wraps to x = 0: %s" % str(Outp.claims_of(c2)[0].c))
	t.check(Outp.outpost_at(c2, Vector2i(Defs.WORLD_W - R, cy)) == int(b2.id), "west across the seam, at the edge")
	t.check(Outp.outpost_at(c2, Vector2i(Defs.WORLD_W - R - 1, cy)) == -1, "west past the edge")
	t.check(Outp.outpost_at(c2, Vector2i(R, cy)) == int(b2.id) and Outp.outpost_at(c2, Vector2i(R + 1, cy)) == -1, "east edge")
	t.check(Outp.outpost_at(c2, Vector2i(-5, cy)) == int(b2.id), "negative x wraps")
	t.check(Outp.claim_owner(s2, Vector2i(Defs.WORLD_W - 10, cy)) == 0 and Outp.claim_owner(s2, Vector2i(10, cy)) == 0, "claim_owner both sides")
	t.check(Outp.land_owner(s2, Vector2i(Defs.WORLD_W - 10, cy)) == 0, "land_owner across the seam")

func test_allowed_in_claim(t) -> void:
	for k in ["woodcutter", "quarry", "forager", "farm", "mine", "well", "dock", "harbour", "airport", "bridge_wood"]:
		t.check(Outp.allowed_in_claim(k), "%s allowed in a claim" % k)
	for k in ["house", "storage", "outpost", "barracks", "research_hut", "crate", "sawmill"]:
		t.check(not Outp.allowed_in_claim(k), "%s not allowed in a claim" % k)
	var s = _sim()
	var c = s.colony
	var y := _row(c)
	var x0: int = c.home.x + 200
	_put(c, x0, y)
	var tx := x0 + 10
	t.check(Outp.claim_tile_error(c, "woodcutter", tx, y) == "", "woodcutter tile in a claim")
	t.check(Outp.claim_tile_error(c, "dock", tx, y) == "", "dock tile in a claim")
	t.check(Outp.claim_tile_error(c, "house", tx, y) == Outp.E_KIND, "house tile in a claim")
	t.check(Outp.claim_tile_error(c, "woodcutter", x0 + R + 5, y) == Outp.E_TOO_FAR, "woodcutter outside every claim")
	# Through Colony.placement_error (the tile rule runs before the terrain checks).
	t.check(c.placement_error("house", tx, y) == Outp.E_KIND, "house in a claim refused: %s" % c.placement_error("house", tx, y))
	t.check(c.placement_error("house", x0 + R + 5, y) == Outp.E_TOO_FAR, "house outside: %s" % c.placement_error("house", x0 + R + 5, y))
	var ew: String = c.placement_error("woodcutter", tx, y)
	t.check(ew != Outp.E_KIND and ew != Outp.E_TOO_FAR, "woodcutter in a claim passes the claim rule: %s" % ew)
	var ed: String = c.placement_error("dock", tx, y)
	t.check(ed != Outp.E_KIND and ed != Outp.E_TOO_FAR, "dock in a claim passes the claim rule: %s" % ed)

# --- Store and removal ---------------------------------------------------------------------------------------------------

func test_store(t) -> void:
	var s = _sim()
	var c = s.colony
	var b := _put(c, c.home.x + 200, _row(c))
	var id := int(b.id)
	t.check(Outp.store_room(c, id) == 0 and Outp.store_add(c, id, Defs.Res.LOGS, 5) == 0, "a blueprint holds nothing")
	t.check(not b.has("ostore"), "no store key on a blueprint")
	c.complete(b)
	t.check(not b.has("ostore"), "no store key until goods arrive")
	t.check(Outp.store_room(c, id) == 200, "room 200: %d" % Outp.store_room(c, id))
	t.check(Outp.store_add(c, id, Defs.Res.STONE, 150) == 150, "150 stone in")
	t.check(Outp.store_add(c, id, Defs.Res.LOGS, 100) == 50, "only 50 logs fit")
	t.check(Outp.store_room(c, id) == 0, "full")
	t.check(Outp.store_add(c, id, Defs.Res.LOGS, 1) == 0, "nothing more")
	var st := Outp.store_of(c, id)
	t.check(st == {Defs.Res.LOGS: 50, Defs.Res.STONE: 150}, "store %s" % str(st))
	t.check(b.ostore.keys() == [Defs.Res.LOGS, Defs.Res.STONE], "keys ascending: %s" % str(b.ostore.keys()))
	st[Defs.Res.LOGS] = 999
	t.check(int(Outp.store_of(c, id)[Defs.Res.LOGS]) == 50, "store_of is a copy")
	t.check(Outp.store_take(c, id, Defs.Res.LOGS, 80) == 50, "take all 50 logs")
	t.check(Outp.store_take(c, id, Defs.Res.LOGS, 1) == 0, "none left")
	t.check(Outp.store_room(c, id) == 50, "room 50")
	t.check(Outp.store_take(c, id, Defs.Res.STONE, 150) == 150 and not b.has("ostore"), "emptied: key gone")
	t.check(Outp.store_add(c, id, 999, 5) == 0 and Outp.store_add(c, id, Defs.Res.LOGS, 0) == 0, "bad good / zero")
	t.check(Outp.store_room(c, 999999) == 0 and Outp.store_of(c, 999999).is_empty(), "unknown id")

func test_removal_guard(t) -> void:
	var s = _sim()
	var c = s.colony
	var y := _row(c)
	var x0: int = c.home.x + 200
	var b := _put(c, x0, y)
	var w := _put(c, x0 + 10, y, "woodcutter")
	t.check(Outp.removal_error(c, b) == "1 of your buildings stand on its land; remove them first", "guard: %s" % Outp.removal_error(c, b))
	t.check(not c.cancel(int(b.id)), "cancel refused while the woodcutter stands")
	t.check(c.building(int(b.id)) != null, "outpost still there")
	t.check(c.cancel(int(w.id)), "the woodcutter blueprint cancels")
	t.check(Outp.removal_error(c, b) == "", "nothing in the claim now")
	t.check(Outp.removal_error(c, w) == "", "other kinds never guarded")
	c.complete(b)
	_put(c, x0 - 10, y, "quarry")
	t.check(c.deconstruct(int(b.id)) == "1 of your buildings stand on its land; remove them first", "deconstruct refused")
	# The store's goods are lost when it goes.
	Outp.store_add(c, int(b.id), Defs.Res.LOGS, 30)
	var n0: int = c.events.size()
	c._remove_building(b)
	t.check(Outp.claims_of(c).is_empty(), "claim gone with the building")
	var said := false
	for i in range(n0, c.events.size()):
		if str(c.events[i]).find("30 goods in its store were lost") >= 0:
			said = true
	t.check(said, "the loss is reported")

# --- Save / load and hashing ---------------------------------------------------------------------------------------------

func test_save_load_round_trip(t) -> void:
	var s = _sim()
	var c = s.colony
	var y := _row(c)
	var b := _put(c, c.home.x + 200, y)
	_put(c, c.home.x - 200, y)   # a blueprint
	c.complete(b)
	Outp.store_add(c, int(b.id), Defs.Res.STONE, 12)
	Outp.store_add(c, int(b.id), Defs.Res.LOGS, 7)
	var text: String = SaveSystem.to_json(s, 1)
	var s2 = Sim.new()
	var err: String = SaveSystem.from_json(text, s2)
	t.check(err == "", "loads: %s" % err)
	if err != "":
		return
	var c2 = s2.colony
	t.check(str(Outp.claims(s2)) == str(Outp.claims(s)), "claims kept: %s vs %s" % [str(Outp.claims(s2)), str(Outp.claims(s))])
	var st: Dictionary = Outp.store_of(c2, int(b.id))
	t.check(st == {Defs.Res.LOGS: 7, Defs.Res.STONE: 12}, "store kept: %s" % str(st))
	for k in st:
		t.check(typeof(k) == TYPE_INT, "store key %s is an int again" % str(k))
	t.check(c2.building(int(b.id)).ostore.keys() == [Defs.Res.LOGS, Defs.Res.STONE], "keys ascending after load")
	t.check(s2.state_hash() == s.state_hash(), "hash equal after load")
	t.check(c2.canonical() == c.canonical(), "canonical equal after load")
	t.check(Outp.store_add(c2, int(b.id), Defs.Res.LOGS, 1) == 1 and c2.building(int(b.id)).ostore.size() == 2, "no duplicate key after load")
	t.check(Outp.claim_owner(s2, Vector2i(posmod(c.home.x + 201, Defs.WORLD_W), y + 1)) == 0, "claim lookups work after load")

func test_no_outpost_hash_unchanged(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var h0: int = s.state_hash()
	var text0: String = s.colony.canonical()
	var save0: String = JSON.stringify(s.to_dict(), "", true)
	var c = s.colony
	t.check(Outp.claims(s).is_empty() and Outp.claims_of(c).is_empty(), "no claims")
	for i in 40:
		var tx: int = c.home.x + i * 37 - 700
		t.check(Outp.claim_owner(s, Vector2i(tx, c.home.y)) == -1, "no claim at %d" % tx)
		var want := 0 if Defs.tile_dist(Vector2i(posmod(tx, Defs.WORLD_W), c.home.y), c.home) <= Defs.COLONY_RADIUS else -1
		t.check(s.land_owner(tx, c.home.y) == want, "land_owner as before at %d" % tx)
	t.check(Outp.store_of(c, int(c.buildings[0].id)).is_empty(), "the crate has no store")
	t.check(s.state_hash() == h0, "queries leave the hash alone")
	t.check(s.colony.canonical() == text0 and JSON.stringify(s.to_dict(), "", true) == save0, "and the canonical / save text")
	t.check(text0.find("\"ostore\"") < 0 and text0.find("\"ocl\"") < 0, "no outpost keys in a world without outposts")
	var s2 = Sim.new()
	s2.new_game(SEED)
	t.check(s2.state_hash() == h0, "same seed, same hash")
