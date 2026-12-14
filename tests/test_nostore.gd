extends RefCounted
## Lane v021-nostore (2026-12-13): the "no storage" softlock from v0.2.1. A friend's only Storage was destroyed,
## the crate was full and he had 0 logs; a Storage costs 40 logs and the logs his woodcutter cut lay on the
## ground forever (ground hauls bailed on room_for 0), so nothing could ever be built again. Now, only when
## storage has no room, a ground pile a Storage / Warehouse site still needs goes straight to that site
## (Hauling.find_haul / start_haul, Colony.store_site_for). Terrain is set up by hand as in test_hauling.gd.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Commands = preload("res://sim/commands.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Hauling = preload("res://sim/hauling.gd")
const T = Defs.Terrain
const R = Defs.Res

const SEED := 4242
const GROVE := [Vector2i(7, -2), Vector2i(8, -2), Vector2i(9, -2), Vector2i(7, -1), Vector2i(8, -1), Vector2i(9, -1),
	Vector2i(7, 1), Vector2i(8, 1), Vector2i(9, 1), Vector2i(7, 2), Vector2i(8, 2), Vector2i(9, 2)]
const WC_SPOTS := [Vector2i(11, -1), Vector2i(11, 0), Vector2i(12, -1), Vector2i(11, 3), Vector2i(5, 3)]
## Where the old (destroyed) Storage stood and where the new one goes: open grass west of the crate.
const OLD_SPOTS := [Vector2i(-4, -5), Vector2i(-4, 3), Vector2i(2, 4)]
const NEW_SPOTS := [Vector2i(-4, 3), Vector2i(2, 4), Vector2i(-4, -5), Vector2i(2, -6)]
const BUILD_MAX := 20000                   # ticks: 40 logs cut, carried and 600 ticks of building, with lots to spare

# --- helpers ---------------------------------------------------------------------------------------

static func _at(s, dx: int, dy: int) -> Vector2i:
	var h: Vector2i = s.colony.home
	return Vector2i(posmod(h.x + dx, Defs.WORLD_W), h.y + dy)

static func _clear(s, dx0: int, dy0: int, dx1: int, dy1: int) -> void:
	for dy in range(dy0, dy1 + 1):
		for dx in range(dx0, dx1 + 1):
			var p := _at(s, dx, dy)
			if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
				s.world.set_tile(p.x, p.y, T.GRASS)

static func _plant(s, offs: Array) -> void:
	for off in offs:
		var p := _at(s, off.x, off.y)
		if not s.world.blocked.has(Defs.tkey(p.x, p.y)):
			s.world.set_tile(p.x, p.y, T.FOREST)

static func _until(s, max_ticks: int, f: Callable) -> int:
	for i in max_ticks:
		s.step()
		if f.call():
			return i + 1
	return -1

static func _spot(s, kind: String, offs: Array) -> Vector2i:
	for off in offs:
		var p := _at(s, off.x, off.y)
		if s.placement_error(kind, p.x, p.y) == "":
			return p
	return Vector2i(-1, -1)

static func _bld(s, id: int):
	for b in s.colony.buildings:
		if int(b.id) == id:
			return b
	return null

static func _kind_count(s, kind: String, done: bool) -> int:
	var n := 0
	for b in s.colony.buildings:
		if b.kind == kind and bool(b.done) == done:
			n += 1
	return n

static func _ground_logs(s) -> int:
	var n := 0
	var g = s.colony.ground
	for ck in g.chunks:
		for tk in g.chunks[ck]:
			var p = g.chunks[ck][tk]
			if Hauling.res_of(int(p[Hauling.K])) == R.LOGS:
				n += int(p[Hauling.N])
	return n

## The friend's game: open grass round the crate, a grove and a staffed woodcutter, a finished Storage that then
## burns down; the crate then fills (stone) and 0 logs are left in stock. Returns the sim with no Storage and no site.
func _nostore_sim():
	var s = Sim.new()
	s.new_game(SEED)
	_clear(s, -5, -7, 14, 7)
	_plant(s, GROVE)
	var c = s.colony
	var wp := _spot(s, "woodcutter", WC_SPOTS)
	var wc: int = c.place("woodcutter", wp.x, wp.y)
	c.debug_complete(wc)
	s.enqueue(Commands.set_workers(s.tick, wc, 1))
	var op := _spot(s, "storage", OLD_SPOTS)
	var old: int = c.place("storage", op.x, op.y)
	c.debug_complete(old)
	s.step()
	var b = _bld(s, old)
	c._release_all_for(old)
	c._remove_building(b)                  # burned / fell in a siege: its room goes
	s.step()
	c.stock[R.LOGS] = 0                    # since then the crate filled up (stone) and every log went on building
	c.stock[R.STONE] += maxi(0, c.room_for(R.LOGS))
	return s

# --- 1. the fix: a new Storage gets built from fresh-cut logs ----------------------------------------

func test_nostore_storage_rebuilt_from_cut_logs(t) -> void:
	var s = _nostore_sim()
	var c = s.colony
	t.check(_kind_count(s, "storage", true) == 0 and _kind_count(s, "storage", false) == 0, "a Storage is left (test setup)")
	t.check(c.room_for(R.LOGS) <= 0, "storage still has room (test setup): %d" % c.room_for(R.LOGS))
	t.check(c.stock[R.LOGS] == 0, "logs in stock (test setup): %d" % c.stock[R.LOGS])
	# Placing a Storage needs no wood in stock (the build dock only dims a short row; the site waits).
	var np := _spot(s, "storage", NEW_SPOTS)
	t.check(np.x >= 0, "no spot for the new Storage (test setup)")
	var before: int = c.buildings.size()
	s.enqueue(Commands.place(s.tick, "storage", np.x, np.y))
	s.step()
	t.check(c.buildings.size() == before + 1 and _kind_count(s, "storage", false) == 1, "a Storage could not be placed with 0 logs")
	var site_id := 0
	for b in c.buildings:
		if b.kind == "storage" and not b.done:
			site_id = int(b.id)
	var cost: int = int(Defs.bdef("storage").cost[R.LOGS])
	var over := [0]
	var built := _until(s, BUILD_MAX, func():
		var b = _bld(s, site_id)
		if b == null:
			return false
		over[0] = maxi(over[0], int(b.delivered[R.LOGS]) - cost)
		return bool(b.done))
	t.check(built > 0, "the Storage was never built in %d ticks: delivered %s, logs on the ground %d" % [BUILD_MAX,
		str(_bld(s, site_id).delivered[R.LOGS]) if _bld(s, site_id) != null else "?", _ground_logs(s)])
	t.check(over[0] == 0, "the site got %d logs more than it costs" % over[0])
	t.check(c.stock[R.LOGS] == 0, "logs reached stock with no room: %d" % c.stock[R.LOGS])
	# Normal hauling is back: logs now land in storage.
	var stocked := _until(s, BUILD_MAX, func(): return c.stock[R.LOGS] >= 6)
	t.check(stocked > 0, "after the Storage was built no logs reached stock in %d ticks (stock %d, ground %d)" % [BUILD_MAX,
		c.stock[R.LOGS], _ground_logs(s)])
	t.check(c.storage_incoming >= 0, "storage_incoming went negative: %d" % c.storage_incoming)

# --- 2. no site, no room: nothing moves and nothing loops ---------------------------------------------

func test_nostore_no_site_waits(t) -> void:
	var s = _nostore_sim()
	var c = s.colony
	var most := 0
	for i in 4000:
		s.step()
		most = maxi(most, _ground_logs(s))
		for a in c.agents:
			if a.task.get("k", "") == "haul" and int(a.task.get("from", 0)) == -2:
				t.check(false, "a colonist took a ground haul with no room and no store site (tick %d)" % s.tick)
				return
	t.check(c.stock[R.LOGS] == 0, "logs reached stock with no room: %d" % c.stock[R.LOGS])
	# Piles stay bounded: the woodcutter stops when its output pile is full.
	t.check(most <= 3 * Defs.OUTPUT_CAP, "logs on the ground kept growing: %d" % most)

## A site that is not a store (a house) gets nothing from the ground with no room: only Storage / Warehouse
## sites take goods straight from the ground, so the rest of the game is unchanged.
func test_nostore_only_store_sites(t) -> void:
	var s = _nostore_sim()
	var c = s.colony
	var hp := _spot(s, "house", NEW_SPOTS)
	t.check(hp.x >= 0, "no spot for a house (test setup)")
	var hid: int = c.place("house", hp.x, hp.y)
	for i in 3000:
		s.step()
	var h = _bld(s, hid)
	t.check(h != null and int(h.delivered[R.LOGS]) == 0 and int(h.incoming[R.LOGS]) == 0,
		"a house site got ground logs with no storage room: %s" % [str(h.delivered) if h != null else "gone"])

# --- 3. a full site stops the trips ------------------------------------------------------------------

func test_nostore_full_site_stops(t) -> void:
	var s = _nostore_sim()
	var c = s.colony
	var np := _spot(s, "storage", NEW_SPOTS)
	var sid: int = c.place("storage", np.x, np.y)
	var b = _bld(s, sid)
	var cost: int = int(Defs.bdef("storage").cost[R.LOGS])
	b.delivered[R.LOGS] = cost            # every log already there: no more trips, nothing promised
	for i in 2000:
		s.step()
		if b.done:
			break
		for a in c.agents:
			if a.task.get("k", "") == "haul" and int(a.task.get("from", 0)) == -2:
				t.check(false, "a ground haul started for a full site (tick %d): %s" % [s.tick, a.task])
				return
	t.check(int(b.incoming[R.LOGS]) == 0 and int(b.delivered[R.LOGS]) == cost, "the full site still got logs: %d + %d" % [
		int(b.delivered[R.LOGS]), int(b.incoming[R.LOGS])])

# --- 4. determinism ----------------------------------------------------------------------------------

func _det_run():
	var s = _nostore_sim()
	var np := _spot(s, "storage", NEW_SPOTS)
	s.enqueue(Commands.place(s.tick, "storage", np.x, np.y))
	return s

func test_nostore_deterministic(t) -> void:
	var a = _det_run()
	var b = _det_run()
	for n in [600, 2000, 5000, 9000]:
		while a.tick < n:
			a.step(); b.step()
		t.check(a.state_hash() == b.state_hash(), "same game, different state at tick %d" % n)
		t.check(a.colony.ground.canonical() == b.colony.ground.canonical(), "ground differs at tick %d" % n)

# --- 5. saves ----------------------------------------------------------------------------------------

## A v0.2.1 save (format 1, nothing new saved) taken after the Storage burned, with logs already on the ground
## and no site: it loads, and placing a Storage then gets it built.
func test_nostore_old_save_recovers(t) -> void:
	var s = _nostore_sim()
	_until(s, 3000, func(): return _ground_logs(s) >= 6)
	t.check(_ground_logs(s) > 0, "no logs on the ground before the save (test setup)")
	var js: String = SaveSystem.to_json(s, 1)
	var l = Sim.new()
	var err := SaveSystem.from_json(js, l)
	t.check(err == "", "the save failed to load: " + err)
	t.check(l.state_hash() == s.state_hash(), "state hash differs right after load")
	var c = l.colony
	t.check(_kind_count(l, "storage", true) == 0 and c.room_for(R.LOGS) <= 0, "the loaded game has storage room (test setup)")
	var np := _spot(l, "storage", NEW_SPOTS)
	l.enqueue(Commands.place(l.tick, "storage", np.x, np.y))
	l.step()
	var built := _until(l, BUILD_MAX, func(): return _kind_count(l, "storage", true) == 1)
	t.check(built > 0, "after loading, the new Storage was never built in %d ticks" % BUILD_MAX)
	var stocked := _until(l, BUILD_MAX, func(): return c.stock[R.LOGS] >= 6)
	t.check(stocked > 0, "after loading and rebuilding, logs never reached stock")

## Saved while a colonist carries logs from the ground to the site: the load matches the running game tick for tick.
func test_nostore_save_mid_site_haul(t) -> void:
	var s = _det_run()
	var mid := _until(s, BUILD_MAX, func():
		for a in s.colony.agents:
			if a.task.get("k", "") == "haul" and int(a.task.get("from", 0)) == -2 and int(a.task.get("to", 0)) != 0:
				return true
		return false)
	t.check(mid > 0, "no colonist ever carried ground logs to the site")
	var d = JSON.parse_string(JSON.stringify(s.to_dict()))
	var l = Sim.new()
	l.from_dict(d)
	t.check(l.state_hash() == s.state_hash(), "state hash differs right after load")
	var ran := 0
	for n in [60, 600, 3000]:
		while ran < n:
			s.step(); l.step()
			ran += 1
		t.check(l.state_hash() == s.state_hash(), "loaded run diverged %d ticks after load" % n)
