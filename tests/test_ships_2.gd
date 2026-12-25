extends RefCounted
## Lane ships-2, three more points about ships and one about deleting a world. Each test names its point.
## 1: a vessel whose way closes on the leg it is on turns before the block, not behind it; a trading ship under way does
##    not trade over a closed way. 2: a vessel without a line goes back to the dock it left, also when another dock shares
##    its berth. 3: a deleted world is gone as a whole at once, or not touched at all.
## tests/run_tests.gd -- test_ships_2

const Defs = preload("res://sim/defs.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")
const TR = preload("res://tests/test_transport.gd")
const B2 = preload("res://tests/test_boats_2.gd")
const S1 = preload("res://tests/test_ships_1224.gd")
const R = Defs.Res

# ---------------------------------------------------------------------------------- 1. the turn before a closed bridge

## A barge with 120 logs leaves (10, 100) at tick 361 along `pts` over open water; at 601 a bridge closes column `deck`;
## the check at tick 1200 (the barge is at x = 70) finds it. `reload`: saved and loaded right before and right after the turn.
## {turned (tick), at (its tile then), far (greatest x it came to), jump (largest step of one tick, in 1/256 tiles),
##  over (ticks on the bridge), home (tick it was back), kept (no goods made or lost), save (the whole state then)}
static func _turned(t, who: String, pts: Array, deck: int, reload: bool) -> Dictionary:
	var s = TR._mk(2)
	for y in range(95, 116):
		s.world.river(y, 0, 200)
	var tr = TR._tr()
	var e: Array = pts[pts.size() - 1]
	var a: int = tr.add_port(s, 0, DT.P_DOCK, 501, TR.A_BERTH, TR.A_LAND, 0, false)
	var b: int = tr.add_port(s, 0, DT.P_DOCK, 502, Vector2i(e[0], e[1]), TR.B_LAND, 0, false)
	var cmd := TR._barge_cmd(a, b)
	cmd.pts = pts
	t.check(tr.apply_line(s, 0, cmd) == Lines.R_OK, "%s: a line" % who)
	tr.buffer_add(s, a, R.LOGS, 120)
	TR._run_to(s, tr, 601)
	for y in range(95, 116):
		s.world.decks[Defs.tkey(deck, y)] = true
	var before := TR._total(s, tr)
	var out := {"turned": 0, "at": Vector2i.ZERO, "far": 0, "jump": 0, "over": 0, "home": 0, "kept": false, "save": ""}
	var v := B2._sailing(tr)
	var last := Vessel.sub_of(v, s.tick) if not v.is_empty() else Vector2i.ZERO
	while s.tick < 4000 and not v.is_empty():
		if reload and s.tick == 1199:
			tr = TR._reload(tr)
		TR._run_to(s, tr, s.tick + 1)
		v = B2._sailing(tr)
		if v.is_empty():
			break
		var at := Vessel.sub_of(v, s.tick)
		out.jump = maxi(out.jump, maxi(absi(at.x - last.x), absi(at.y - last.y)))
		last = at
		var x := at.x / Defs.SUB
		out.far = maxi(out.far, x)
		out.over += int(x == deck)
		if out.turned == 0 and int(v.to) == a:
			out.turned = s.tick
			out.at = Vessel.tile_of(v, s.tick)
			if reload:
				tr = TR._reload(tr)
	for d in tr.vessels_of(0):
		if int(d.at) == a:
			out.home = s.tick
	out.kept = TR._total(s, tr) == before
	out.save = TR._js(tr)
	return out

func _check_turn(t, who: String, pts: Array, deck: int, far: int, over := 0) -> void:
	var r := _turned(t, who, pts, deck, false)
	t.check(r.turned == 1200, "%s: found by the check at 1200 (%d)" % [who, r.turned])
	t.check(r.far == far, "%s: it comes as far as x = %d (%d), the bridge is at %d" % [who, far, r.far, deck])
	t.check(r.over <= over, "%s: never over the closed bridge (%d ticks on it)" % [who, r.over])
	t.check(r.jump <= Defs.SUB / 14 + 2, "%s: no jump (%d of 256 in one tick)" % [who, r.jump])
	# 14 ticks a tile: out to the turn, back again
	t.check(r.home > 0 and absi(r.home - (361 + 2 * 14 * (far - 10))) <= 2 * 14, "%s: home again at %d" % [who, r.home])
	t.check(r.kept, "%s: no goods made or lost" % who)
	var q := _turned(t, who + ", saved", pts, deck, true)
	t.check(q == r, "%s: the same after save and load" % who)

func test_p1_long_leg(t) -> void:
	_check_turn(t, "straight", [[10, 100], [110, 100]], 90, 89)
	_check_turn(t, "one tile ahead", [[10, 100], [110, 100]], 71, 70)
	_check_turn(t, "second leg", [[10, 100], [60, 100], [110, 100]], 90, 89)

## Tiles exactly on a slanting line are rare: it turns on the last one of them, or else where it is.
func test_p1_slanting_leg(t) -> void:
	_check_turn(t, "every 20th tile", [[10, 100], [110, 105]], 95, 90)
	_check_turn(t, "no such tile", [[10, 100], [110, 107]], 90, 70)

## The bridge comes down on the very tile it is on.
func test_p1_under_the_bridge(t) -> void:
	_check_turn(t, "on its tile", [[10, 100], [110, 100]], 70, 70, 14)

## As before: the leg it is on is open, a later one is not: it turns at the waypoint.
func test_p1_block_on_a_later_leg(t) -> void:
	_check_turn(t, "later leg", [[10, 100], [80, 100], [110, 100]], 90, 80)

## The way closes while the trading ship is under way to you: it does not trade, it goes home with what it brought.
func test_p1_trading_ship_under_way(t) -> void:
	var never := S1._trip(t, "out")
	var r := S1._trip(t, "sail")
	t.check(r[0].has("sail") and not r[0].has("in") and not r[0].has("trade"), "it does not land and trade (%s)" % [r[0].keys()])
	t.check(r[0].has("home") and not r[0].has("sailb"), "it goes home (%s)" % [r[0].keys()])
	t.check(r[1] == never[1], "nothing bought or sold, nothing lost (%s, never sailed %s)" % [r[1], never[1]])
	t.check(r[2] > never[2], "home later than one that never sailed (%d, %d)" % [r[2], never[2]])
	t.check(r[4] == 1 and r[5], "you are told once (%d, said %s)" % [r[4], r[5]])

# -------------------------------------------------------------------------------- 2. back to the dock it really left

## Docks a and c share the berth (10, 100), a has the lower number. A barge from c, its line gone at tick 500, meets a
## bridge at x = 90. `how`: "" / "saved" / "old" (saved by a version that did not keep the dock). [port it turned to, a, c, kept]
static func _shared(t, how: String) -> Array:
	var w: Array = TR._river()
	var s = w[0]
	var tr = w[1]
	var c: int = tr.add_port(s, 0, DT.P_DOCK, 503, TR.A_BERTH, Vector2i(10, 101), 0, false)
	t.check(int(w[2]) < c and tr.apply_line(s, 0, TR._barge_cmd(c, w[3])) == Lines.R_OK, "a line from the second dock")
	tr.buffer_add(s, c, R.LOGS, 120)
	TR._run_to(s, tr, 500)
	t.check(tr.apply_line_del(s, 0, {"line": int(tr.lines_of(0)[0].id)}) == Lines.R_OK, "the line is gone")
	s.world.decks[Defs.tkey(90, 100)] = true
	var before := TR._total(s, tr)
	if how != "":
		var d: Dictionary = JSON.parse_string(TR._js(tr))
		if how == "old":
			for v in d.vessels:
				v.erase("fp")
		tr = TR._tr()
		tr.from_dict(null, d)
	TR._run_to(s, tr, 1201)
	var v := B2._sailing(tr)
	var to := int(v.get("to", 0))
	TR._run_to(s, tr, 4000)
	return [to, int(w[2]), c, TR._total(s, tr) == before and tr.vessels.is_empty(), TR._js(tr)]

func test_p2_shared_berth(t) -> void:
	var r := _shared(t, "")
	t.check(r[0] == r[2], "back to the dock it left (%d, went to %d, the other is %d)" % [r[2], r[0], r[1]])
	t.check(r[3], "it got there, no goods made or lost")
	var q := _shared(t, "saved")
	t.check(q == r, "the same after save and load (to %d, %d)" % [q[0], r[0]])

func test_p2_old_save(t) -> void:
	var r := _shared(t, "old")
	t.check(r[0] == r[1] and r[3], "a save without the dock: the first one at that berth, as before (%d)" % r[0])

## Only a vessel at sea without a line has it: the state of all others is as it was.
func test_p2_only_when_set(t) -> void:
	var w: Array = TR._river()
	w[1].apply_line(w[0], 0, TR._barge_cmd(w[2], w[3], 0, [], 2))
	w[1].buffer_add(w[0], w[2], R.LOGS, 140)
	TR._run_to(w[0], w[1], 700)
	t.check(TR._js(w[1]).find("\"fp\"") < 0, "on a line: not in the save")
	w[1].apply_line_del(w[0], 0, {"line": int(w[1].lines_of(0)[0].id)})
	TR._run_to(w[0], w[1], 4000)
	t.check(w[1].vessels.is_empty() and TR._js(w[1]).find("\"fp\"") < 0, "arrived: gone again")

# --------------------------------------------------------------------------------------------- 3. deleting a world

var TMP := "user://test_tmp/%d/ships2/" % OS.get_process_id()

func _store():
	WorldStore.gate = Callable()
	WorldLock.own_pid = 0
	if DirAccess.dir_exists_absolute(TMP):
		WorldStore._remove_tree(TMP)
	DirAccess.make_dir_recursive_absolute(TMP + "worlds/")
	return WorldStore.new(TMP + "worlds/")

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

## A world with a save and a folder in it. Its id.
static func _world(st) -> String:
	var id := String(st.create_world("Gone", 7, Defs.Difficulty.CHILL, "").id)
	_put(st.world_dir(id) + "world.json", "{}")
	DirAccess.make_dir_recursive_absolute(st.world_dir(id) + "backups/a/")
	_put(st.world_dir(id) + "backups/a/world.json", "{}")
	return id

static func _files(dir: String) -> Array:
	var out := Array(DirAccess.get_files_at(dir)) + Array(DirAccess.get_directories_at(dir))
	out.sort()
	return out

## The whole folder leaves the list in one move, before the first file goes, and while we hold the lock.
func test_p3_gone_as_a_whole(t) -> void:
	var st = _store()
	var id := _world(st)
	var dir: String = st.world_dir(id)
	var was := _files(dir)
	var seen: Array = []
	WorldStore.gate = func(op: String, from: String, _to: String) -> bool:
		if op == "move" and from == st.root + id:
			seen.append(_files(dir))
			seen.append(int(WorldLock.read(dir).get("pid", 0)))
		return true
	t.check(st.delete_world(id) and st.refused == "", "deleted")
	WorldStore.gate = Callable()
	t.check(seen.size() == 2, "the folder was moved once (%s)" % [seen])
	if seen.size() == 2:
		for f in was:
			t.check(seen[0].has(f), "%s was still there then" % f)
		t.check(seen[1] == WorldLock.me(), "under our lock")
	t.check(_files(st.root) == [], "nothing is left (%s)" % [_files(st.root)])
	t.check(_world(st) == id and st.list_worlds().size() == 1, "a new world can have its name")
	_store()

## The folder can not be moved: not one file is deleted, the lock is free again.
func test_p3_a_failed_move(t) -> void:
	var st = _store()
	var id := _world(st)
	var dir: String = st.world_dir(id)
	var was := _files(dir)
	WorldStore.gate = func(op: String, from: String, _to: String) -> bool:
		return op != "move" or from != st.root + id
	t.check(not st.delete_world(id) and st.refused == "held", "not deleted, and why (%s)" % st.refused)
	WorldStore.gate = Callable()
	t.check(_files(dir) == was, "every file is there, no lock: %s, were %s" % [_files(dir), was])
	t.check(st.has_save(id) and st.list_worlds().size() == 1, "still in the list")
	t.check(st.delete_world(id), "and later it works")
	_store()

## Windows: somebody reads a file in it. Linux deletes it all the same.
func test_p3_an_open_file(t) -> void:
	var st = _store()
	var id := _world(st)
	var dir: String = st.world_dir(id)
	var was := _files(dir)
	var f := FileAccess.open(dir + "world.json", FileAccess.READ)
	var ok: bool = st.delete_world(id)
	if OS.get_name() == "Windows":
		t.check(not ok and st.refused == "held", "not deleted, and why (%s)" % st.refused)
		t.check(_files(dir) == was, "every file is there: %s, were %s" % [_files(dir), was])
		f.close()
		ok = st.delete_world(id)
	else:
		f.close()
	t.check(ok and _files(st.root) == [], "deleted (%s)" % [_files(st.root)])
	_store()

## The program ended while it deleted: nobody sees what is left, and the next start removes it. A world only named so stays.
func test_p3_cut_off(t) -> void:
	var st = _store()
	var id := _world(st)
	var left := id + ".deleted-412-1766650000"
	t.check(DirAccess.rename_absolute(st.root + id, st.root + left) == OK, "half deleted")
	var other := _world(st)
	t.check(DirAccess.rename_absolute(st.root + other, st.root + "my.deleted-world") == OK, "a folder he named himself")
	t.check(st.list_worlds().size() == 1 and st.list_worlds()[0].id == "my.deleted-world", "not in the list (%s)" % [st.list_worlds()])
	t.check(st.world_meta(left).is_empty() and not st.has_save(left) and not st._valid_id(left), "not to be opened or restored")
	t.check(not st.write_into(left, func() -> bool: return true), "nor written into")
	t.check(DirAccess.dir_exists_absolute(st.root + left), "it is there until the next start")
	st = WorldStore.new(st.root)
	t.check(_files(st.root) == ["my.deleted-world"], "the next start removes it, and only it (%s)" % [_files(st.root)])
	_store()
