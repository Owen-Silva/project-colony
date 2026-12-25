extends Node
## Lane server-mode: this process hosts one world with no window and no colony of its own.
##   <exe> --headless -- --server <world_id> [--name=N] [--civ=C] [--port=P] [--profile=N] [--address=A[,B]] [--old-keys=on|off]
## (the editor binary needs `--path <project>` too). main._ready sees `--server` and hands over here before it builds
## any view, HUD or title. The world loads from user://worlds/<id>/ (a world with only its meta, as Create New World
## and New World to Host leave it, lands and is saved first), then a Session with `server = true` (net/session.gd)
## hosts it on 127.0.0.1:<port> (default Session.PORT), mp.json next to the save as a normal host. Players join as
## usual; this install's key (same --profile) and the keys linked to colony 0 play colony 0 and are its admin.
## stdout: exactly one `COLONY SERVER READY port=<p> world=<id> code=<invite>` once it listens (never the key), or
## one line saying why it could not start. Exit codes: 0 stopped (the admin's Stop, or a close request: saved first),
## 2 port busy (the Session.port_problem line is printed: one server per world/port), 3 world missing or could not
## load / land / save, 4 could not host.
## `-- --server <world_id> --restore=<backup|latest>` puts a dated backup back (game/server_backup.gd) and exits: 0 =
## done, 3 = not (the line says why). A file `server.stop` in the world's folder stops the server like the admin's Stop
## (the host kit's Stop Server, tools/host/).
## --address (lane net-key): the name players reach this server by, e.g. play.example.org. A player's proof is made for
## the address they dialled, and one made for another server is refused here. None = any is taken, with one warning.
## --old-keys=off: a colony still on a player key from before signed joins needs a claim code (saved in mp.json; on = again).
## Saves: every main.AUTOSAVE_SECONDS while players are on, when a new colony lands, once when the last player leaves
## (the session goes idle), on stop and on a clean exit. Real launches only (not tests): 60 frames a second while players are on, IDLE_FPS while
## nobody is (headless Godot otherwise spins a whole core).

const Session = preload("res://net/session.gd")
const Sim = preload("res://sim/sim.gd")
const Universe = preload("res://sim/space/universe.gd")
const Defs = preload("res://sim/defs.gd")
const Commands = preload("res://sim/commands.gd")
const Settings = preload("res://ui/settings.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")   # lane v021-J2: the jobs setting on a load
const WorldLock = preload("res://game/world_lock.gd")   # lane sm2-lock: one process per world folder
const WorldStore = preload("res://game/world_store.gd")   # lane v021-names: shown_planet (the meta name in every welcome)
const Backup = preload("res://game/server_backup.gd")   # lane server-prep: dated copies, restore, repair after a crash

const READY_LINE := "COLONY SERVER READY port=%d world=%s code=%s"
const CODE_LINE := "COLONY SERVER NEW CODE world=%s code=%s"   # after READY, each time the code changed (a ban, the admin's New code)
const EXIT_OK := 0
const EXIT_PORT := 2
const EXIT_WORLD := 3
const EXIT_HOST := 4
const PLAY_FPS := 60
const IDLE_FPS := 10
const STOP_FILE := "server.stop"
const STOP_LOOK_S := 1.0       # seconds between looks for STOP_FILE
const STOP_FLUSH_MS := 500     # after a stop, the session keeps polling this long so the refusals go out

var main                       # game/main.gd: world_store, prefs, mp_key, server_quit, new_sim / land_sandbox
var args: Array = []           # the user args (after --)
var real := false              # a real launch (not a test): frame cap, and a close request saves before quitting
var world_id := ""
var port: int = Session.PORT
var uni                        # SPACE: every world of the game (sim/space/universe.gd); after a round trip: live_uni()
var sim                        # home, uni's own (after a join round trip the session's ls.sim: see live_sim())
var net                        # net/session.gd (null until it hosts)
var state := ""                # "" starting, "ready" hosting, "stopping" saved and flushing, "done", "failed"
var exit_code := -1            # the code passed to quit (-1 = still running)
var _lock_dir := ""            # lane sm2-lock: the world folder whose WorldLock this server holds
var why := ""                  # why it could not start ("" = it did)
var ready_line := ""           # the READY line; its code follows a change (printed once: a change prints CODE_LINE)
var _shown_code := ""          # the invite code last printed
var saves := 0                 # how many saves ran (tests)
var save_error := ""           # the last save's error ("" = saved)
var stop_flush_ms := -1        # -1 = STOP_FLUSH_MS on a real launch, 0 in tests (no wait; the 3 frames still apply)
var _autosave_t := 0.0
var _play_t := 0.0
var _was_idle := true
var _look_t := 0.0
var _saving_why = null         # the reason of the save being written on the store's thread (null = none runs)
var _colonies := 0             # colonies in the world as last saved (a new one is saved at once)
var _stop_at := 0
var _stop_frames := 0         # frames since stop(): it quits after 3 (the session polls first each frame: 2 full polls send the refusals)

## `--server` (with or without its id) in the user args: this process is a server.
static func wanted(a: Array) -> bool:
	for x in a:
		if String(x) == "--server" or String(x).begins_with("--server="):
			return true
	return false

## The world id after --server (or --server=<id>); "" = none given.
static func server_id(a: Array) -> String:
	for i in a.size():
		var x := String(a[i])
		if x.begins_with("--server="):
			return x.substr(9)
		if x == "--server" and i + 1 < a.size() and not String(a[i + 1]).begins_with("--"):
			return String(a[i + 1])
	return ""

## --<name>=<value> from the user args ("" = not given).
static func opt(a: Array, key: String) -> String:
	for x in a:
		if String(x).begins_with("--" + key + "="):
			return String(x).substr(key.length() + 3)
	return ""

func _ready() -> void:
	if stop_flush_ms < 0:
		stop_flush_ms = STOP_FLUSH_MS if real else 0
	if real:
		Engine.max_fps = IDLE_FPS
		get_tree().set_auto_accept_quit(false)   # a close request saves first (_notification)
	start()

## Land or load the world, then host it. Returns the exit code it failed with, or -1 when it is hosting.
func start() -> int:
	world_id = server_id(args)
	var p := opt(args, "port")
	if p != "":
		if not p.is_valid_int() or int(p) < 1 or int(p) > 65535:
			return _fail(EXIT_HOST, "--port=%s is not a port number." % p)
		port = int(p)
	var store = main.world_store
	var restore := opt(args, "restore")
	if restore != "":
		return _restore(store, restore)
	var busy: String = Session.port_problem(port)
	if busy != "":
		return _fail(EXIT_PORT, busy)
	var meta: Dictionary = store.world_meta(world_id) if world_id != "" else {}
	if meta.is_empty() and not store.has_save(world_id):
		return _fail(EXIT_WORLD, "No world '%s' in %s (give the folder name of a world after --server)." % [world_id, store.root])
	# Lane sm2-lock: never two processes on one world (two writers of one save). A game that has it open wins.
	var held: Dictionary = WorldLock.take(store.world_dir(world_id), "server", port)
	if not held.is_empty():
		return _fail(EXIT_WORLD, lock_line(world_id, held, WorldLock.path(store.world_dir(world_id))))
	_lock_dir = store.world_dir(world_id)
	var mix := _repair(store)
	if mix != "":
		return _fail(EXIT_WORLD, "Could not open world '%s': %s" % [world_id, mix])
	meta = store.world_meta(world_id)   # (a crash can leave the world without its name card: _repair puts it back)
	if meta.is_empty():
		return _fail(EXIT_WORLD, "World '%s' in %s has lost its meta.json, and there is no copy of it." % [world_id, store.root])
	DirAccess.remove_absolute(_lock_dir + STOP_FILE)   # (an old ask to stop is not for this run)
	if store.has_save(world_id):
		uni = Universe.new()
		sim = uni.home
		var err: String = store.load_sim(world_id, uni)
		if err != "":
			return _fail(EXIT_WORLD, "Could not load world '%s': %s" % [world_id, err])
		if String(store.load_note) != "":
			print("Project Colony server: world '%s': %s" % [world_id, store.load_note])
		HostColony.jobs_after_load(sim, bool(main.prefs.jobs))   # lane v021-J2: the jobs setting on a disk load
		settle(sim)
	else:
		# A world with only its meta lands here, like main._land_new_world (same sim recipe, same order), and is
		# saved at once so it can be played again.
		sim = main.new_sim(int(meta.get("seed", 0)), int(meta.get("difficulty", Defs.Difficulty.CHILL)), main.land_citizens(meta, main.prefs.citizens),
			Sim.GEN_GAME, 1 if main.prefs.jobs else 0)   # lane v021-J2: the jobs setting
		uni = Universe.around(sim)
		settle(sim)
		main.land_sandbox(sim, meta)
		var serr := save()
		if serr != "":
			return _fail(EXIT_WORLD, "Could not save the new world '%s' (%s), so it was not hosted." % [world_id, serr])
	main.uni = uni
	main.sim = sim
	main.world_id = world_id
	net = Session.new()
	if "server" in net:
		net.server = true
	net.players_path = "user://mp/players_%s.json" % world_id
	net.world_name = WorldStore.shown_planet(meta.get("planet_name"), int(sim.seed))   # lane v021-names: the meta name in every welcome
	net.mp_path = store.world_dir(world_id) + "mp.json"   # next to the world's save (= main.host_world)
	if String(main.mp_key) != "":
		net.key_override = main.mp_key
	add_child(net)
	main.net = net
	net.attached.connect(_on_attached)
	if net.has_signal("stop_requested"):
		net.stop_requested.connect(stop)
	var host_name := opt(args, "name").strip_edges()
	if host_name == "" or Session.name_error(host_name) != "":
		host_name = Session.saved_name("Host")
	var civ := opt(args, "civ").strip_edges()
	net.my_civ = civ if civ != "" and Session.name_error(civ) == "" else Session.default_civ(host_name)
	net.own_addresses = Session.addresses_from(args)
	if net.own_addresses.is_empty():
		if opt(args, "address").strip_edges() != "":   # (never quietly less careful than asked)
			return _fail(EXIT_HOST, "Could not host world '%s': --address is not an address (give a name like play.example.org)." % world_id)
		print("Project Colony server: %s" % Session.NO_ADDRESS)
	var herr: String = net.start_host(uni, host_name, port)
	if herr != "":
		return _fail(EXIT_HOST, "Could not host world '%s': %s" % [world_id, herr])
	if opt(args, "old-keys") in ["on", "off"]:
		net.set_old_keys(opt(args, "old-keys") == "on")
	var ok: Dictionary = net.old_keys()
	if not ok.pids.is_empty():
		print("Project Colony server: colonies still on an old player key: %s (old keys are %s)" % [
			", ".join(ok.pids.map(func(p): return str(p))), "on" if ok.on else "off"])
	state = "ready"
	_colonies = sim.players.size()
	_was_idle = _idle()
	_shown_code = String(net.code)
	ready_line = READY_LINE % [port, world_id, _shown_code]
	print(ready_line)
	return -1

## A ban or the admin's New code changed the invite code: the log must not leave the dead one as the last word.
func _show_code() -> void:
	if net == null or String(net.code) == _shown_code:
		return
	_shown_code = String(net.code)
	ready_line = READY_LINE % [port, world_id, _shown_code]
	print(CODE_LINE % [world_id, _shown_code])

## Under the world's lock, before anything of it is read. "" or why it must not be opened.
func _repair(store) -> String:
	var u: Dictionary = Backup.undo_restore(store.world_dir(world_id))
	if u.error != "":
		return u.error
	if u.note != "":
		print("Project Colony server: world '%s': %s" % [world_id, u.note])
	for line in Backup.repair(store.world_dir(world_id)):
		print("Project Colony server: world '%s': %s" % [world_id, line])
	return ""

## --restore=<name|latest>: under the world's lock, so never while a server or a game has it.
func _restore(store, name: String) -> int:
	var dir: String = store.world_dir(world_id)
	if not store._valid_id(world_id) or not DirAccess.dir_exists_absolute(dir):
		return _fail(EXIT_WORLD, "No world '%s' in %s (give the folder name of a world after --server)." % [world_id, store.root])
	var held: Dictionary = WorldLock.take(dir, "server", port)
	if not held.is_empty():
		return _fail(EXIT_WORLD, lock_line(world_id, held, WorldLock.path(dir)))
	_lock_dir = dir
	var r: Dictionary = Backup.restore(dir, name, Backup.local_now())
	if r.error != "":
		return _fail(EXIT_WORLD, "Could not restore world '%s': %s" % [world_id, r.error])
	_fail(EXIT_OK, "COLONY SERVER RESTORED world=%s backup=%s kept=%s" % [world_id, r.name, r.kept if r.kept != "" else "-"])
	return EXIT_OK

## As main._attach does for a world it opens (normal hosting does the same before start_host): never paused, and the
## host colony's held intents (move, attack, gather) stopped at the loaded tick.
static func settle(s) -> void:
	s.paused = false
	var stop_move: Dictionary = Commands.move(s.tick, 0, 0)
	stop_move["gait"] = "walk"
	s.enqueue(stop_move)
	s.enqueue(Commands.attack(s.tick, false, 0))
	s.enqueue(Commands.gather(s.tick, -1, 0))

## The world as it runs now: after a join round trip every machine reloads, and the session's lockstep holds the
## reloaded sim.
func live_sim():
	if net != null and net.ls != null and net.ls.sim != null:
		return net.ls.sim
	return sim

## Every world as it runs now (live_sim() is its home): what a save writes.
func live_uni():
	if net != null and net.ls != null and net.ls.uni != null:
		return net.ls.uni
	return uni

func _on_attached(s, _first: bool) -> void:
	uni = live_uni()
	sim = s
	main.uni = uni
	main.sim = s

## The session holds the world still: nobody joining or playing (before net/session.gd has idle(): never).
func _idle() -> bool:
	return net != null and net.has_method("idle") and bool(net.idle())

func _process(delta: float) -> void:
	if state == "stopping":
		# The session (process_priority -10) polls before this every frame, so the refusals and closes it queued at Stop
		# go out: quit on the 3rd frame counting the Stop's own (2 full polls after it), and not before stop_flush_ms.
		_stop_frames += 1
		if _stop_frames >= 3 and Time.get_ticks_msec() >= _stop_at:
			_finish()
		return
	if state != "ready":
		return
	_show_code()
	_look_t += delta
	if _look_t >= STOP_LOOK_S:
		_look_t = 0.0
		if FileAccess.file_exists(_lock_dir + STOP_FILE):
			DirAccess.remove_absolute(_lock_dir + STOP_FILE)
			stop()
			return
	var idle := _idle()
	if real:
		Engine.max_fps = IDLE_FPS if idle else PLAY_FPS
	if not idle:
		_play_t += delta
		_autosave_t += delta
	_collect(false)
	if _saving_why != null:
		_was_idle = _was_idle and idle
		return   # one save at a time: what asks for the next one still asks when this one is on disk
	var s = live_sim()
	if s != null and s.players.size() > _colonies:
		# mp.json holds the newcomer's key at once: a crash before the next save would forget their colony
		_save_start("a new colony landed")
	elif idle:
		if not _was_idle:
			_save_start("the last player left")
	else:
		if _autosave_t >= main.AUTOSAVE_SECONDS:
			_save_start("")
	_was_idle = idle

## Save the world into its folder (meta + play time + the save, as main.save_world), all of it now. "" = saved.
func save() -> String:
	_collect(true)
	var s = _save_begin()
	if s != null:
		save_error = main.world_store.save_sim(world_id, s, Settings.VERSION)
		_saved()
	return save_error

## The running server's save: the world is copied now, the rest is on the store's thread (_collect reports it).
func _save_start(when: String) -> void:
	var s = _save_begin()
	if s != null:
		save_error = main.world_store.save_sim_start(world_id, s, Settings.VERSION)
		if main.world_store.save_busy():
			_saving_why = when
			return
		_saved()
	_report(save_error, when)

## Takes in the save that was being written, once it is done (wait: now, however long it takes).
func _collect(wait: bool) -> void:
	if _saving_why == null:
		return
	var r: Dictionary = main.world_store.save_wait() if wait else main.world_store.save_poll()
	if r.is_empty():
		return
	var when := String(_saving_why)
	_saving_why = null
	save_error = r.error
	_saved()
	_report(save_error, when)

## What comes before each save. The world to save, or null (save_error says why).
func _save_begin():
	_autosave_t = 0.0
	saves += 1
	var s = live_sim()
	var store = main.world_store
	var meta: Dictionary = store.world_meta(world_id)
	if s == null or meta.is_empty():
		save_error = "the world is gone"
		return null
	if s.colony != null and bool(s.colony.sandbox):
		meta["world_type"] = "sandbox"        # the world list tag follows /sandbox on|off (as main.save_world)
	else:
		meta.erase("world_type")
	store.save_meta(meta)
	store.add_play_time(world_id, _play_t)
	_play_t = 0.0
	_colonies = s.players.size()
	return live_uni()   # SPACE: the whole game

## After each save: the dated copy. On this thread, with the save on disk: it reads mp.json, which the session writes.
func _saved() -> void:
	# Not before it hosts: a new world's first save is made before mp.json is, and that backup would have no invite code.
	if save_error == "" and state == "ready":
		var b: Dictionary = Backup.after_save(main.world_store.world_dir(world_id), Backup.local_now())
		if b.error != "":
			print("Project Colony server: backup failed: " + b.error)
		elif b.name != "":
			print("Project Colony server: backup %s" % b.name)

func _report(err: String, when: String) -> void:
	if err != "":
		print("Project Colony server: autosave failed: " + err)
	elif when != "":
		print("Project Colony server: saved (%s)" % when)

## The admin's Stop (session stop_requested), or a close request: save, let the refusals go out, close, quit(0).
func stop() -> void:
	if state != "ready":
		return
	var err := save()
	print("Project Colony server: stopping, world %s" % ("saved" if err == "" else "NOT saved: " + err))
	state = "stopping"
	_stop_at = Time.get_ticks_msec() + maxi(stop_flush_ms, 0)
	_stop_frames = 0   # never quit here (this may run inside the session's tick): _process ends it after the flush frames

func _finish() -> void:
	if state == "done":
		return
	state = "done"
	if net != null:
		net.close()
	print("COLONY SERVER STOPPED world=%s" % world_id)
	_quit(EXIT_OK)

## Lane sm2-lock: the one line a refused start prints (held = the live WorldLock of another process).
static func lock_line(id: String, held: Dictionary, file: String) -> String:
	if String(held.get("kind", "")) == "server":
		return "World '%s' is already running as a server on port %d (process %d)." % [id, int(held.get("port", 0)), int(held.get("pid", 0))]
	return "World '%s' is open in Project Colony (process %d): leave the world there first. (No game has it open? Delete %s.)" % [
		id, int(held.get("pid", 0)), ProjectSettings.globalize_path(file)]

func _unlock() -> void:
	if _lock_dir != "":
		WorldLock.release(_lock_dir, "server")
		_lock_dir = ""

func _fail(code: int, line: String) -> int:
	state = "failed"
	why = line
	print(line)
	if net != null:
		net.close()
	_quit(code)
	return code

func _quit(code: int) -> void:
	exit_code = code
	_unlock()
	if main != null and main.server_quit.is_valid():
		main.server_quit.call(code)
	elif is_inside_tree():
		get_tree().quit(code)

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if state == "ready":
			stop()
		elif state != "stopping" and real:
			_quit(exit_code if exit_code >= 0 else EXIT_OK)

## Leaving the tree some other way (the engine quitting, a test freeing main): still save and let the port go.
func _exit_tree() -> void:
	_collect(true)   # a save still being written lands before the world is let go
	_unlock()   # lane sm2-lock (the save below needs no lock: this process is the only writer until it exits)
	if state == "ready" or state == "stopping":
		if state == "ready":
			save()
		state = "done"
		if net != null:
			net.close()
