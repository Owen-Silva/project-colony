extends RefCounted
## Lane server-prep: the server's dated backups, restore, crash repair, the stop file and the save a new colony gets
## (game/server_backup.gd, game/server_main.gd). Only user://test_tmp/<pid>/server_backup*/ and test ports.

const App = preload("res://tests/test_server_app.gd")
const Backup = preload("res://game/server_backup.gd")
const ServerMain = preload("res://game/server_main.gd")
const WorldLock = preload("res://game/world_lock.gd")
const WorldStore = preload("res://game/world_store.gd")
const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const WorldMp = preload("res://net/world_mp.gd")

static func _put(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

static func _at(s: String) -> int:
	return int(Time.get_unix_time_from_datetime_string(s))

func test_server_backup_names(t) -> void:
	var now := _at("2026-12-27T18:30:05")
	t.check(Backup.name_of(now) == "2026-12-27_18-30-05" and Backup.time_of("2026-12-27_18-30-05") == now, "name <-> time (%s)" % Backup.name_of(now))
	for bad in ["", "backup", "2026-12-27_18-30-05.part", "2026-13-41_18-30-05", "2026-02-29_18-30-05", "2026-12-27_24-30-05", "2026-12-27 18-30-05"]:
		t.check(Backup.time_of(bad) == -1, "'%s' is not a backup" % bad)

## A week of play, a backup every 30 minutes for 4 hours a day: the 12 newest plus one per day stay.
func test_server_backup_keeps_last_and_daily(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_keep/w/"
	_put(dir + "world.json", "{\"a\":1}")
	_put(dir + "meta.json", "{\"name\":\"W\"}")
	_put(dir + "mp.json", "{\"code\":\"X\"}")
	var made := 0
	for day in 20:
		for half in 8:
			var now := _at("2026-12-01T18:00:00") + day * 86400 + half * 1800
			var r := Backup.after_save(dir, now)
			made += 1 if r.name != "" and r.error == "" else 0
			t.check(Backup.after_save(dir, now + 180).name == "", "no second copy three minutes later")
	var all := Backup.names(dir)
	t.check(made == 160, "one backup every 30 minutes (%d)" % made)
	t.check(String(all[0]) == "2026-12-20_21-30-00", "the newest is first (%s)" % all[0])
	var dates := {}
	for n in all:
		dates[String(n).left(10)] = true
	# The 12 newest: 8 of Dec 20 + 4 of Dec 19; then the last of each date back to Dec 7.
	t.check(all.size() == 24 and dates.size() == 14 and all.has("2026-12-07_21-30-00") and not all.has("2026-12-06_21-30-00"),
		"the 12 newest + the last of each of 14 dates (%d backups, %d dates)" % [all.size(), dates.size()])
	for f in ["world.json", "meta.json", "mp.json"]:
		t.check(Backup.good(Backup.root(dir) + String(all[0]) + "/" + f), "a backup holds %s" % f)
	t.check(Backup.due(dir, _at("2026-12-21T00:00:01")), "a new date is due at once")
	_put(dir + "world.json", "{cut sho")
	t.check(Backup.make(dir, _at("2026-12-22T00:00:00")).error != "" and Backup.names(dir).size() == 24, "an unreadable save is never backed up")
	WorldStore._remove_tree(dir.trim_suffix("/"))

## net/world_mp.gd save(): through mp.json.tmp, so a write that can not finish leaves the old mp.json whole.
func test_server_mp_json_whole_or_old(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_mpwhole/"
	var mp = WorldMp.new()
	mp.path = dir + "mp.json"
	mp.code = "FIRST"
	mp.save()
	var first := FileAccess.get_file_as_string(dir + "mp.json")
	t.check(first.contains("FIRST") and Backup.good(dir + "mp.json"), "saved")
	t.check(not FileAccess.file_exists(dir + "mp.json.tmp"), "no .tmp left behind")
	DirAccess.make_dir_absolute(dir + "mp.json.tmp")   # (the .tmp can not be written)
	mp.code = "SECOND"
	mp.save()
	t.check(FileAccess.get_file_as_string(dir + "mp.json") == first, "a save that can not write leaves the old file whole")
	DirAccess.remove_absolute(dir + "mp.json.tmp")
	mp.save()
	t.check(FileAccess.get_file_as_string(dir + "mp.json") == first.replace("FIRST", "SECOND"), "the next one lands, same shape")
	_put(dir + "mp.json.tmp", first)   # (a crash between the write and the rename, mp.json gone)
	DirAccess.remove_absolute(dir + "mp.json")
	var back = WorldMp.new()   # (a friend's own game has no repair step: it reads the .tmp itself)
	t.check(not back.open(dir + "mp.json") and back.code == "FIRST", "opened from the whole .tmp")
	t.check(Backup.repair(dir).size() == 1 and FileAccess.get_file_as_string(dir + "mp.json") == first, "the whole .tmp is used")
	WorldStore._remove_tree(dir.trim_suffix("/"))

## Friends are playing while a backup is made: it copies the save, it does not read all of it.
func test_server_backup_is_quick(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_quick/w/"
	var rows: Array = []
	for i in 40000:
		rows.append({"id": i, "at": [i % 512, i / 512], "kind": "tree", "left": 12.5})
	_put(dir + "world.json", JSON.stringify({"rows": rows}))
	var t0 := Time.get_ticks_usec()
	t.check(Backup.good(dir + "world.json"), "the save reads")
	var parse := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	var r := Backup.make(dir, _at("2026-12-27T18:00:00"))
	var made := Time.get_ticks_usec() - t0
	t.check(r.error == "" and Backup.good(Backup.root(dir) + r.name + "/world.json"), "a whole backup (%s)" % r.error)
	t.check(made < parse, "a backup (%d us) costs less than reading the save once (%d us)" % [made, parse])
	for cut in ["", "{", "{\"rows\": [1, 2"]:
		_put(dir + "world.json", cut)
		t.check(Backup.make(dir, _at("2026-12-27T19:00:00")).error != "", "a save cut short is not backed up (%d bytes)" % cut.length())
	WorldStore._remove_tree(dir.trim_suffix("/"))

func test_server_backup_repair(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_repair/w/"
	t.check(Backup.repair(dir).is_empty(), "a new world: nothing to repair")
	_put(dir + "world.json", "{\"a\":1}")
	_put(dir + "meta.json", "{\"name\":\"W\"}")
	_put(dir + "mp.json", "{\"code\":\"OLD\"}")
	Backup.after_save(dir, _at("2026-12-27T18:00:00"))
	_put(dir + "mp.json", "{\"code\":\"NEW\"}")
	Backup.after_save(dir, _at("2026-12-27T18:03:00"))
	t.check(Backup.repair(dir).is_empty(), "good files are left alone")
	_put(dir + "mp.json", "")   # (a power cut between the truncate and the write)
	DirAccess.remove_absolute(dir + "meta.json")
	var notes := Backup.repair(dir)
	t.check(notes.size() == 2, "both files put back (%s)" % [notes])
	t.check(FileAccess.get_file_as_string(dir + "mp.json").contains("NEW"), "mp.json from the last save, not the older backup")
	t.check(FileAccess.get_file_as_string(dir + "meta.json").contains("\"W\""), "meta.json from the backup")
	_put(dir + "mp.json", "{cut")
	_put(dir + "mp.prev.json", "{cut")
	Backup.repair(dir)
	t.check(FileAccess.get_file_as_string(dir + "mp.json").contains("OLD"), "no good copy of the last save: the newest backup's")
	WorldStore._remove_tree(dir.trim_suffix("/"))

## Lane fix-1222: a restore turns back the world, not who may come in: today's invite code and ban list stay exactly as they
## are. A current mp.json that can't be read does not stop it: the code and the bans come from the copy a cut-off write left
## beside it (lane save-safe), and with no such copy the backup's goes back as it was.
func test_server_backup_restore_keeps_bans_and_code(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_bans/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Bans", 2468, Defs.Difficulty.CHILL, "").get("id", ""))
	var wd: String = store.world_dir(id)
	var sim = Sim.new()
	sim.new_game(2468)
	store.save_sim(id, sim, 1)
	var old := "{\"code\":\"OLDCODE\",\"banned\":[\"b1\",\"b2\"],\"players\":{\"k\":{\"name\":\"Ann\"}}}"
	_put(wd + "mp.json", old)
	var now := _at("2026-12-27T18:00:00")
	var made := Backup.make(wd, now)
	t.check(made.error == "" and made.name != "", "a backup ('%s')" % made.error)
	for c in [["[\"b2\",7,\"b3\"]", ["b2", "b3"]], ["[]", []], ["\"x\"", ["b1", "b2"]]]:   # b1 was forgiven after the backup; no list: the backup's
		var cur: String = "{\"code\":\"NEWCODE\",\"banned\":%s,\"players\":{}}" % c[0]
		_put(wd + "mp.json", cur)
		now += 60
		var r := Backup.restore(wd, String(made.name), now)
		var d = JSON.parse_string(FileAccess.get_file_as_string(wd + "mp.json"))
		t.check(r.error == "" and d is Dictionary and d.get("code") == "NEWCODE" and d.get("banned") == c[1],
			"today's code and today's ban list %s (%s)" % [c[0], d])
		t.check(d is Dictionary and d.get("players") == {"k": {"name": "Ann"}}, "the backup's players")
	for spare in [".old", ".tmp"]:   # (11 restores in all: from the 13th copy of the day on prune deletes `made`)
		_no_spares(wd)
		_put(wd + "mp.json", "{\"code\":")
		_put(wd + "mp.json" + spare, "{\"code\":\"NEWCODE\",\"banned\":[\"b2\",\"b3\"],\"players\":{}}")
		now += 60
		var r1 := Backup.restore(wd, String(made.name), now)
		var d := Backup._read(wd + "mp.json")
		t.check(r1.error == "" and d.get("code") == "NEWCODE" and d.get("banned") == ["b2", "b3"] and d.get("players") == {"k": {"name": "Ann"}},
			"unreadable, with a good mp.json%s: its code and bans, the backup's players (%s, '%s')" % [spare, d, r1.error])
	for cur in ["", "not json", "{\"code\":", "[1]", "{\"code\": nonsense}"]:
		_no_spares(wd)
		_put(wd + "mp.json", cur)
		now += 60
		var r := Backup.restore(wd, String(made.name), now)
		t.check(r.error == "" and FileAccess.get_file_as_string(wd + "mp.json") == old, "unreadable ('%s'): restored as the backup has it ('%s')" % [cur, r.error])
	_no_spares(wd)
	DirAccess.remove_absolute(wd + "mp.json")
	var r2 := Backup.restore(wd, String(made.name), now + 60)
	t.check(r2.error == "" and FileAccess.get_file_as_string(wd + "mp.json") == old, "none there: the backup's ('%s')" % r2.error)
	WorldStore._remove_tree(dir.trim_suffix("/"))

## No copy of mp.json beside it.
static func _no_spares(wd: String) -> void:
	for f in ["mp.json.old", "mp.json.tmp", "mp.prev.json"]:
		if FileAccess.file_exists(wd + f):
			DirAccess.remove_absolute(wd + f)

## A real server: its stop makes a backup; --restore puts it back, keeps what it replaced, and refuses a held world.
func scene_test_server_backup_restore(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_restore/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv Back", 2468, Defs.Difficulty.CHILL, "").get("id", ""))
	var wd: String = store.world_dir(id)
	var port: int = App.free_port()
	var m = App._server(t, dir, ["--server", id, "--port=%d" % port])
	var s = m.server
	t.check(s.state == "ready", "the server is up (%s)" % s.why)
	if s.net == null:
		App._drop_server(t, m)
		return
	s.net.log_lines = false
	var tick0 := int(s.sim.tick)
	t.check(s.save() == "", "saved")
	var names := Backup.names(wd)
	t.check(names.size() == 1, "a save makes the first backup (%s)" % [names])
	t.check(FileAccess.get_file_as_string(Backup.root(wd) + String(names[0]) + "/mp.json").contains(String(s.net.code)),
		"with the invite code, also on a new world's first run")
	# The stop file (the host kit's Stop Server): a normal stop, exit 0, the file gone.
	_put(wd + ServerMain.STOP_FILE, "")
	s._process(ServerMain.STOP_LOOK_S)
	t.check(s.state == "stopping" and not FileAccess.file_exists(wd + ServerMain.STOP_FILE), "server.stop stops it (state %s)" % s.state)
	App._frames(s, 4)
	t.check(s.state == "done" and s.exit_code == ServerMain.EXIT_OK, "... saved and quit 0 (%s, %d)" % [s.state, s.exit_code])
	App._drop_server(t, m)
	# Play on: the world on disk moves past the backup.
	var sim = Sim.new()
	t.check(store.load_sim(id, sim) == "", "loads")
	sim.tick = tick0 + 5000
	store.save_sim(id, sim, 1)
	var code := FileAccess.get_file_as_string(wd + "mp.json")
	_put(wd + "mp.json", "{\"code\":\"OTHER\",\"banned\":[\"b1\"]}")
	# Held by a running server: refused, nothing changed.
	var l := FileAccess.open(WorldLock.path(wd), FileAccess.WRITE)
	l.store_string(JSON.stringify({"pid": OS.get_process_id(), "port": 0, "kind": "game", "started": int(Time.get_unix_time_from_system()), "exe": ""}))
	l.close()
	WorldLock.own_pid = 999999
	m = App._server(t, dir, ["--server", id, "--restore=latest"])
	t.check(m.server.exit_code == ServerMain.EXIT_WORLD and FileAccess.get_file_as_string(wd + "mp.json").contains("OTHER"),
		"a world in use is not restored (exit %d, '%s')" % [m.server.exit_code, m.server.why])
	App._drop_server(t, m)
	WorldLock.own_pid = 0
	DirAccess.remove_absolute(WorldLock.path(wd))
	m = App._server(t, dir, ["--server", id, "--restore=2020-01-01_00-00-00"])
	t.check(m.server.exit_code == ServerMain.EXIT_WORLD and m.server.why.contains("no backup"), "no such backup: exit 3 ('%s')" % m.server.why)
	App._drop_server(t, m)
	m = App._server(t, dir, ["--server", id, "--restore=" + String(names[0])])
	t.check(m.server.exit_code == ServerMain.EXIT_OK and m.server.why.begins_with("COLONY SERVER RESTORED world=%s backup=%s" % [id, names[0]]),
		"restored (exit %d, '%s')" % [m.server.exit_code, m.server.why])
	App._drop_server(t, m)
	var back = Sim.new()
	t.check(store.load_sim(id, back) == "" and int(back.tick) == tick0, "the world is the backup's (tick %d, want %d)" % [back.tick, tick0])
	var was_mp: Dictionary = JSON.parse_string(code)
	var now_mp: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(wd + "mp.json"))
	t.check(now_mp.get("code", "") == "OTHER" and now_mp.get("banned", []) == ["b1"],
		"the invite code and the bans stay today's (lane fix-1222: %s, %s)" % [now_mp.get("code", ""), now_mp.get("banned", [])])
	was_mp.erase("code")
	was_mp.erase("banned")
	now_mp.erase("code")
	now_mp.erase("banned")
	t.check(now_mp == was_mp and not was_mp.is_empty(), "all the rest, its players too, is the backup's")
	var kept := Backup.names(wd)
	var was = Sim.new()
	t.check(kept.size() == 2 and WorldStore._load_checked(Backup.root(wd) + String(kept[0]) + "/world.json", was) == "" and int(was.tick) == tick0 + 5000,
		"what it replaced is a backup too (%s)" % [kept])
	t.check(not FileAccess.file_exists(WorldLock.path(wd)), "the world is let go")
	store.delete_world(id)
	t.check(not DirAccess.dir_exists_absolute(wd), "deleting the world deletes its backups")

## A colony that lands is saved on the next frame, not up to three minutes later.
func scene_test_server_saves_new_colony(t) -> void:
	var dir: String = App._tmp(t) + "server_backup_land/"
	var store = WorldStore.new(dir + "worlds/")
	var id := String(store.create_world("Srv New", 1357, Defs.Difficulty.CHILL, "").get("id", ""))
	var m = App._server(t, dir, ["--server", id, "--port=%d" % App.free_port()])
	var s = m.server
	t.check(s.state == "ready" and s.saves == 1, "up, saved once on landing (saves %d)" % s.saves)
	if s.net != null:
		s.net.log_lines = false
		var was: int = s.saves
		s._process(0.0)
		t.check(s.saves == was, "nothing new: no save")
		s._colonies = s.sim.players.size() - 1   # (as if one had just landed)
		s._process(0.0)
		t.check(s.saves == was + 1 and s._colonies == s.sim.players.size(), "the new colony is saved at once (saves %d -> %d)" % [was, s.saves])
		s._process(0.0)
		t.check(s.saves == was + 1, "... once")
	App._drop_server(t, m)
	store.delete_world(id)
