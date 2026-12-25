extends RefCounted
## Lane small-rules: small faults of v0.3.2 that a player can meet. Auto-discovered by tests/run_tests.gd. Files only
## under user://test_tmp/<pid>/, removed afterwards.
## First part, a write that is cut off: a power cut between any two steps of a write leaves the files as they are listed
## here, and a file written moments before can come back cut short or full of zeros. The world must be there every time.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const WorldStore = preload("res://game/world_store.gd")
const WorldLock = preload("res://game/world_lock.gd")
const WorldMp = preload("res://net/world_mp.gd")
const Backup = preload("res://game/server_backup.gd")
const Commands = preload("res://sim/commands.gd")
const Limits = preload("res://tests/test_v031_limits.gd")
const Session = preload("res://net/session.gd")
const World = preload("res://sim/world.gd")
const DT = preload("res://sim/transport/defs_transport.gd")
const Vessel = preload("res://sim/transport/vessel.gd")
const Lines = preload("res://sim/transport/lines.gd")
const TR = preload("res://tests/test_transport.gd")
const B2 = preload("res://tests/test_boats_2.gd")
const Industry = preload("res://sim/industry.gd")
const Levels = preload("res://sim/levels.gd")
const Fix13 = preload("res://tests/test_freight_fix13.gd")
const Orders = preload("res://tests/test_v031_orders.gd")
const Contracts = preload("res://sim/econ/contracts.gd")
const CE = preload("res://sim/econ/commands_econ.gd")
const Econ = preload("res://sim/econ/econ.gd")
const R = Defs.Res

var ROOT := "user://test_tmp/%d/worlds_small_rules/" % OS.get_process_id()

func _fresh():
	if DirAccess.dir_exists_absolute(ROOT):
		WorldStore._remove_tree(ROOT)
	return WorldStore.new(ROOT)

static func _put(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

static func _zeros(path: String, n: int) -> void:
	var b := PackedByteArray()
	b.resize(n)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(b)
	f.close()

static func _text(path: String) -> String:
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""

## The object in a file by itself, {} = none (the store's own reading looks at the copies too).
static func _obj(path: String) -> Dictionary:
	var j := JSON.new()
	return j.data if j.parse(_text(path)) == OK and j.data is Dictionary else {}

static func _gone(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

## Files <path>, .tmp and .old exactly as given ("" = not there; "0" = zeros).
static func _lay(path: String, main: String, tmp: String, old: String) -> void:
	for e in [[path, main], [path + ".tmp", tmp], [path + ".old", old]]:
		_gone(e[0])
		if e[1] == "0":
			_zeros(e[0], 300)
		elif e[1] != "":
			_put(e[0], e[1])

## Every state a write from `a` to `b` can be cut in: [what, main, tmp, old, the readable answer].
static func _cuts(a: String, b: String) -> Array:
	var half := b.left(b.length() / 2)
	return [["the new one half written", a, half, "", a], ["the new one written", a, b, "", a],
		["the old one put aside", "", b, a, b], ["put aside, the new one still in the cache", "", "0", a, a],
		["put aside, the new one cut short", "", half, a, a], ["swapped", b, "", a, b],
		["swapped, then zeros", "0", "", a, a], ["swapped, then cut short", half, "", a, a], ["swapped, then empty", " ", "", a, a]]

func test_small_rules_name_card_cut_off(t) -> void:
	var st = _fresh()
	var id := String(st.create_world("First", 77, Defs.Difficulty.CHILL, "").id)
	var card: String = st.world_dir(id) + "meta.json"
	var a := _text(card)
	t.check(st.rename_world(id, "Second") and _text(card + ".old") == a and not FileAccess.file_exists(card + ".tmp"), "a write keeps the one before it")
	var b := _text(card)
	for c in _cuts(a, b):
		_lay(card, c[1], c[2], c[3])
		var want := "First" if c[4] == a else "Second"
		var m: Dictionary = st.world_meta(id)
		t.check(String(m.get("name", "")) == want and st.list_worlds().size() == 1, "%s: the world is '%s' (want %s)" % [c[0], m.get("name", "GONE"), want])
		t.check(st.rename_world(id, "Third") and String(st.world_meta(id).get("name", "")) == "Third" and not _obj(card).is_empty(), "%s: the next write lands" % c[0])
		_zeros(card, 200)
		t.check(not st.world_meta(id).is_empty(), "%s: and that one can be cut too" % c[0])
	# Two writes within a second (each save does that): neither may be on the disk yet, so the copy that is stays.
	_lay(card, a, "", "")
	st.rename_world(id, "Second")
	st.rename_world(id, "Third")
	t.check(_text(card + ".old") == a, "a file just written does not push out the copy that is safe")
	# Nothing to read at all is still nothing.
	_lay(card, "0", "0", "")
	t.check(st.world_meta(id).is_empty() and st.list_worlds().is_empty(), "no good copy: no world made up")
	WorldStore._remove_tree(ROOT)

func test_small_rules_friends_list_cut_off(t) -> void:
	var st = _fresh()
	var id := String(st.create_world("Mp", 77, Defs.Difficulty.CHILL, "").id)
	var path: String = st.world_dir(id) + "mp.json"
	var mp = WorldMp.new()
	t.check(mp.open(path), "a new record")
	mp.code = "AAAA-AAAA"
	mp.players = {"k1": 0}
	mp.save()
	var a := _text(path)
	mp.players["k2"] = 1
	mp.save()
	var b := _text(path)
	t.check(_text(path + ".old") == a and not FileAccess.file_exists(path + ".tmp"), "a write keeps the one before it")
	for c in _cuts(a, b):
		for server in [false, true]:
			_lay(path, c[1], c[2], c[3])
			if server:
				Backup.repair(st.world_dir(id))
			var back = WorldMp.new()
			t.check(not back.open(path) and back.code == "AAAA-AAAA" and int(back.players.get("k1", -1)) == 0, "%s (server %s): every friend is a stranger" % [c[0], server])
			t.check(back.players.size() == (1 if c[4] == a else 2), "%s (server %s): %d players" % [c[0], server, back.players.size()])
			back.save()
			t.check(_text(path) == c[4], "%s (server %s): the next write lands" % [c[0], server])
	WorldStore._remove_tree(ROOT)

func test_small_rules_lock_cut_off(t) -> void:
	var st = _fresh()
	var dir: String = st.world_dir(String(st.create_world("Lock", 77, Defs.Difficulty.CHILL, "").id))
	for i in 2:
		WorldLock.take(dir, "game")
	t.check(not FileAccess.file_exists(WorldLock.path(dir) + ".old"), "a lock keeps no copy")
	t.check(WorldLock.release(dir) and WorldLock.read(dir).is_empty(), "a lock let go stays gone")
	WorldStore._remove_tree(ROOT)

## The first save of a world, whole, but cut off before it got its name: it was not loaded and the world landed anew.
func test_small_rules_first_save_cut_off(t) -> void:
	var st = _fresh()
	var id := String(st.create_world("New", 4242, Defs.Difficulty.CHILL, "").id)
	var dir: String = st.world_dir(id)
	var s = Sim.new()
	s.new_game(4242)
	for i in 5:
		s.step()
	t.check(st.save_sim(id, s, 1) == "", "saved")
	var text := _text(dir + "world.json")
	for c in [["whole", "", "", text, true], ["half", "", "", text.left(text.length() / 2), false],
			["after a broken one", "{ cut", "", text, true], ["after two broken ones", "{ cut", "{ cut", text, true]]:
		for e in [["world.json", c[1]], ["world.prev.json", c[2]], ["world.tmp.json", c[3]]]:
			_gone(dir + e[0])
			if e[1] != "":
				_put(dir + e[0], e[1])
		var got = Sim.new()
		t.check(st.has_save(id) == c[4], "%s: has_save" % c[0])
		var err: String = st.load_sim(id, got)
		t.check((err == "") == c[4], "%s: load says '%s'" % [c[0], err])
		if c[4] and err == "":
			t.check(got.state_hash() == s.state_hash() and st.load_note.contains("cut off"), "%s: the same world, and it is said ('%s')" % [c[0], st.load_note])
			t.check(_text(dir + "world.json") == text and not FileAccess.file_exists(dir + "world.tmp.json"), "%s: it is the save now" % c[0])
			t.check(st.save_sim(id, got, 1) == "" and st.load_sim(id, Sim.new()) == "" and st.load_note == "", "%s: and play goes on" % c[0])
	WorldStore._remove_tree(ROOT)

## A server's restore from a backup: cut anywhere, there is a world, and never the backup's old ban list.
func test_small_rules_restore_cut_off(t) -> void:
	var st = _fresh()
	var id := String(st.create_world("Back", 4242, Defs.Difficulty.CHILL, "").id)
	var dir: String = st.world_dir(id)
	var s = Sim.new()
	s.new_game(4242)
	st.save_sim(id, s, 1)
	_put(dir + "mp.json", "{\"code\":\"OLD\",\"banned\":[],\"players\":{\"k\":0}}")
	var now := int(Time.get_unix_time_from_datetime_string("2026-12-27T18:00:00"))
	var made := Backup.make(dir, now)
	for i in 10:
		s.step()
	st.save_sim(id, s, 1)
	var newer := _text(dir + "world.json")
	_put(dir + "mp.json", "{\"code\":\"NEW\",\"banned\":[\"bad\"],\"players\":{}}")
	# The world's own file can not be written (a folder stands in the way): the restore stops there, the world is as it was.
	# (.restore: the copy beside it since lane save-safe. .new: its name before, for the red proof in tools/qa/small_red.txt.)
	for e in [".restore", ".new"]:
		DirAccess.make_dir_absolute(dir + "world.json" + e)
	var errs: int = t._errs.count
	var r := Backup.restore(dir, String(made.name), now + 60)
	Fix13.new()._expect_errors(t, errs, 1, "world.json.")   # (the engine's own line about the folder in the way)
	t.check(r.error != "", "stopped")
	t.check(_text(dir + "world.json") == newer, "the world is as it was")
	for e in [".restore", ".new"]:
		DirAccess.remove_absolute(dir + "world.json" + e)
	r = Backup.restore(dir, String(made.name), now + 120)
	t.check(r.error == "" and _text(dir + "world.prev.json") == newer, "the save it replaces is the previous one ('%s')" % r.error)
	for e in [".old", ".new", ".restore", ".before"]:
		t.check(not FileAccess.file_exists(dir + "world.json" + e), "no second big copy stays (%s)" % e)
	var d := _obj(dir + "mp.json")
	t.check(d.get("code") == "NEW" and d.get("banned") == ["bad"] and d.get("players", {}).has("k"), "today's door, the backup's colonies (%s)" % [d])
	_gone(dir + "world.json")   # (cut between the two renames)
	var got = Sim.new()
	t.check(st.has_save(id) and st.load_sim(id, got) == "" and got.state_hash() == s.state_hash(), "cut between the two renames: the world of before the restore")
	WorldStore._remove_tree(ROOT)

# ------------------------------------------------------------------------------------------------ power, level 6 and 7

## A power station of level 6 or 7 (solar tower, fusion plant) burns nothing, so it has no recipe: its workers' next step
## was a script error, every time one looked for work.
func test_small_rules_power_station_without_fuel(t) -> void:
	for lv in [6, 7]:
		var s = Sim.new()
		s.new_game(4242)
		var c = s.colony
		c.tech.done["power"] = true
		var id := 0
		for d in range(3, 40):
			for e in [Vector2i(d, 0), Vector2i(-d, 0), Vector2i(0, d), Vector2i(0, -d)]:
				if id == 0:
					id = c.place("coal_generator", c.home.x + e.x, c.home.y + e.y)
		var b = c.building(id)
		if b == null:
			t.check(false, "a power station stands")
			return
		c.debug_complete(id)
		var a: Dictionary = c.agents[0]
		# A cycle begun while it still burned coal: dropped, the coal comes back; finished, it is fuel.
		c.set_lv(b, 5)
		b.inp[R.COAL] = 50
		a.task = {"k": "craft", "s": "go", "b": id}
		Industry.arrive_craft(c, a)
		var took: int = 50 - b.inp[R.COAL]
		t.check(took > 0 and a.task.get("w", false), "level 5 burns coal (%d)" % took)
		c.set_lv(b, lv)
		Industry.release_craft(c, a)
		t.check(b.inp[R.COAL] == 50, "level %d: a dropped cycle gives its coal back (%d of 50)" % [lv, b.inp[R.COAL]])
		b.fuel = 0
		Industry.finish_craft(c, a)
		t.check(int(b.fuel) > 0 and a.task.get("k", "") != "craft", "level %d: a cycle begun before ends (fuel %d)" % [lv, int(b.fuel)])
		# And the station itself.
		t.check(not Levels.row(b).has("craft"), "level %d has no recipe" % lv)
		a.task = {}
		a.wait = 0
		Industry.think_craft(c, a, b)
		t.check(int(a.wait) == 60 and a.task.get("k", "") != "craft", "level %d: nothing to make, he looks again later (wait %d)" % [lv, int(a.wait)])
		a.task = {"k": "craft", "s": "go", "b": id}
		Industry.arrive_craft(c, a)
		t.check(a.task.get("k", "") != "craft", "level %d: on his way there as it got the level: he turns to something else" % lv)

# ------------------------------------------------------------------------------------------------ Allow, too late

## The host presses Allow or Deny on a request that has just run out, or that is answered already: nothing happens and he
## is told so. (A command without a player is the host's own and always runs.)
func test_small_rules_allow_too_late(t) -> void:
	for how in ["ran out", "answered"]:
		for op in ["grant", "deny"]:
			var h = Limits._host([1])
			var ran: Array = h.ls._sys   # what would run in the next bundle
			var cmd := Commands.set_paused(1, true)
			h._on_request(2, 1, cmd)
			t.check(h.world_requests().size() == 1, "%s, %s: a request waits" % [how, op])
			if how == "answered":
				t.check(h.call(op, cmd, 1) == "" and ran.size() == (1 if op == "grant" else 0), "%s, %s: the first answer counts" % [how, op])
			else:
				for k in h._asks:
					h._asks[k].until = 0
			ran.clear()
			var why: String = h.call(op, cmd, 1)
			t.check(why == Session.ASK_GONE and ran.is_empty(), "%s, %s: nothing runs and it is said ('%s', %d ran)" % [how, op, why, ran.size()])
			t.check(h.grant(cmd) == "" and ran.size() == 1, "%s, %s: the host's own command runs" % [how, op])
			h.free()

# ------------------------------------------------------------------------------------------------ a block behind a ship

## A line is blocked while its ship is at sea: behind the ship it sails on and arrives, ahead of it it turns back.
func test_small_rules_new_block_behind_a_ship(t) -> void:
	for behind in [true, false]:
		var what: String = "behind" if behind else "ahead"
		var w = World.new(20261213, 2)
		var rows: Array = B2._rows(w)
		if rows.is_empty():
			t.check(false, "a row of deep water")
			return
		var s = TR._mk(1)
		s.world = w
		var tr = B2._fleet(t, s, rows.slice(0, 1), 1)
		while B2._sailing(tr).is_empty() and s.tick < 5000:
			B2._run_ahead(s, tr, s.tick + 1)
		var v: Dictionary = B2._sailing(tr)
		if v.is_empty():
			t.check(false, "a ship leaves")
			return
		var x0: int = rows[0][1]
		while int(v.st) == Vessel.ST_SAILING and Vessel.tile_of(v, s.tick).x < x0 + 250 and s.tick < 20000:
			B2._run_ahead(s, tr, s.tick + 1)
		var l: Dictionary = tr.lines_of(0)[0]
		var to := int(v.to)
		var end := int(v.t1)
		t.check(int(l.state) == Lines.ST_OK and int(v.wait) == 0, "%s: well under way on an open line" % what)
		var x: int = x0 + (60 if behind else 900)
		w.tile(x, rows[0][0])
		w.set_tile(x, rows[0][0], Defs.Terrain.GRAVEL)
		B2._run_ahead(s, tr, (s.tick / DT.RECHECK + 1) * DT.RECHECK)
		t.check(int(l.state) == Lines.ST_BLOCKED, "%s: the block is seen" % what)
		if not behind:
			t.check(int(v.wait) == Lines.R_BLOCKED and int(v.to) != to, "ahead: the ship turns back")
			continue
		t.check(int(v.wait) == 0 and int(v.to) == to and int(v.t1) == end, "behind: the ship sails on (wait %d)" % int(v.wait))
		B2._run_ahead(s, tr, end)
		t.check(int(v.at) == to and int(v.st) != Vessel.ST_SAILING, "behind: and arrives (at %d, want %d)" % [int(v.at), to])

# ------------------------------------------------------------------------------------------------ cancelled contracts

## 500 contracts posted and cancelled in one hour: only the last few stay in the list, whatever else is in it.
func test_small_rules_cancelled_contracts_pile_up(t) -> void:
	var o = Orders.new()
	var e = o._econ()[0]
	var ct = e.contracts
	var sp: Dictionary = o._supply({"budget": 1, "qty": 1})
	for i in 3:
		t.check(e.apply_command(CE.post_contract(0, sp), null) == "", "contract %d is posted" % i)
	ct.items[1].state = "done"
	ct.items[2].state = "no_bids"
	var last := -1
	var most := 0
	for i in 500:
		if e.apply_command(CE.post_contract(0, sp), null) != "":
			t.check(false, "post %d: %s" % [i, ct.last_error()])
			return
		last = ct.next_cid - 1
		if e.apply_command(CE.cancel_contract(0, last), null) != "":
			t.check(false, "cancel %d" % i)
			return
		most = maxi(most, ct.items.size())
		if i == Contracts.KEEP_FINISHED - 1:
			t.check(ct.items.size() == 3 + Contracts.KEEP_FINISHED, "a few cancelled ones all stay in the history")
	var cids: Array = []
	for it in ct.items:
		cids.append(int(it.cid))
	var want: Array = [0, 1, 2]
	want.append_array(range(last - Contracts.KEEP_FINISHED + 1, last + 1))
	t.check(most <= 3 + Contracts.KEEP_FINISHED, "500 posts and cancels leave at most %d rows" % most)
	t.check(cids == want, "the others and the newest cancelled ones stay, in order: %d rows" % cids.size())
	var e2 = Econ.new()
	e2.from_dict(JSON.parse_string(JSON.stringify(e.to_dict())))
	t.check(e2.contracts.items == ct.items and e2.contracts.next_cid == ct.next_cid, "a save keeps the same list")
