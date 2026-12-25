extends RefCounted
## Lane server-mode step 0 (2026-12-10, qa-mp Finding 1): Multiplayer > New World to Host > Create > names > Continue
## on a fresh profile must land the world, save it and host it, and every hosting failure must say why on the page the
## player is looking at. Scene tests on a real main with its real title (the old tests/test_mp_title.gd check only saw
## the signal fire). Uses only user://test_tmp/<pid>/mp_host_new*/ and a test key: never the player's key or name.

const Session = preload("res://net/session.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Contract = preload("res://ui/contract.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

const KEY := "c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00"

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

## A port nobody listens on (never the game's own 41730: a real game on the runner must not matter).
static func free_port() -> int:
	return NetPorts.own_port()

func _new_main(t, tag: String):
	var m = load("res://game/main.gd").new()
	var dir := _tmp(t) + "mp_host_new_%s/" % tag
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.mp_key = KEY
	m.host_port = free_port()
	m.title.remember_name = false   # never the player's saved name
	return m

func _end(m, was: int) -> void:
	if m.net != null:
		m._net_close()
	Contract.unbind_net()
	Session.mp_ui = was
	for w in m.world_store.list_worlds():
		m.world_store.delete_world(String(w.id))
	m.queue_free()

## Title > Multiplayer > New World to Host > Create > names > Continue on a fresh profile.
func _create_to_names(t, m, name: String, seed: String) -> String:
	m.title.show_page("multiplayer")
	m.title.new_world_to_host()
	var id: String = m.title.create_from_form(name, seed, 1)
	t.check(id != "" and m.title.current_page() == "names", "Create (to host) goes to the names page: '%s' page %s" % [id, m.title.current_page()])
	t.check(not m.world_store.has_save(id), "Create alone writes no save yet (the old bug's precondition)")
	m.title._join_name.text = "Hosty"
	m.title._name_changed("Hosty")
	return id

func scene_test_mp_host_new_world_hosts_and_saves(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _new_main(t, "ok")
	t.check(m.title.visible and not m.playing and m.host_port > 0, "fresh profile on the title (port %d)" % m.host_port)
	var id := _create_to_names(t, m, "Host New", "4321")
	t.check(m.title.names_continue(), "names Continue accepted")
	t.check(m.net != null and String(m.net.role) == "host", "the session is hosting after Continue (net %s, toast '%s', host line '%s')"
		% [m.net, m.hud._toast, m.title._host_label.text])
	if m.net == null:
		_end(m, was)
		return
	m.net.log_lines = false
	t.check(String(m.net.code) != "", "an invite code")
	t.check(m.playing and not m.title.visible and m.world_id == id, "the new world is open (world '%s')" % m.world_id)
	t.check(m.sim.seed == 4321, "the world landed on the form's seed (%d)" % m.sim.seed)
	t.check(m.world_store.has_save(id), "the new world was saved before hosting")
	var back = Sim.new()
	t.check(m.world_store.load_sim(id, back) == "" and back.seed == 4321, "the saved world loads again (seed %d)" % back.seed)
	t.check(FileAccess.file_exists(m.world_store.world_dir(id) + "mp.json"), "mp.json sits next to the world's save")
	t.check(Contract.session() == m.net, "the host's session is MY session")
	t.check(m.landing_laws == null or not m.landing_laws.is_open(), "no Landing laws card in a shared world")
	# Save & Quit, then Host Selected World: the world hosted before hosts at once, same world.
	m.quit_to_title()
	t.check(m.net == null and m.title.visible and not m.playing, "Save & Quit closes the session")
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	t.check(m.title.hosted_before(id), "the title sees the world as hosted before")
	t.check(m.title.host_selected() and m.net != null and String(m.net.role) == "host" and m.sim.seed == 4321,
		"Host Selected World hosts the same world again")
	_end(m, was)

func _sky(s) -> String:
	return "sun %s, weather %s" % ["on" if s.sun_on else ("coming" if s.sun_pending else "off"), "on" if s.weather_on else ("coming" if s.wx_pending else "off")]

## v0.3.3: a world made with "+ New world" on the Multiplayer page starts with the plain sky, also when it is first
## opened later or by a server; a world made with Create New World has the real sun and live weather.
func scene_test_mp_host_new_world_plain_sky(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _new_main(t, "sky")
	var sun: bool = Sim.sun_new_worlds
	var wx: bool = Sim.weather_new_worlds
	# Hosted at once.
	var id := _create_to_names(t, m, "Host Sky", "4321")
	t.check(m.title.names_continue() and m.net != null, "hosting")
	if m.net == null:
		_end(m, was)
		return
	m.net.log_lines = false
	t.check(_sky(m.sim) == "sun off, weather off", "a new hosted world has the plain sky (%s)" % _sky(m.sim))
	t.check(Sim.sun_new_worlds == sun and Sim.weather_new_worlds == wx, "the new-world settings are back as they were")
	m.quit_to_title()
	var back = Sim.new()
	t.check(m.world_store.load_sim(id, back) == "" and _sky(back) == "sun off, weather off", "and so has its save (%s)" % _sky(back))
	# Made to host, Back on the names page, then played alone first: still the world that was made to host.
	var id2 := _create_to_names(t, m, "Host Later", "4322")
	m.title.back()
	t.check(m.title.current_page() != "names" and not m.world_store.has_save(id2), "left the names page, nothing landed")
	m._land_new_world(id2)
	t.check(m.playing and m.world_id == id2 and _sky(m.sim) == "sun off, weather off", "made to host, opened later: the plain sky (%s)" % _sky(m.sim))
	m.quit_to_title()
	# "+ New world", Cancel, then the normal Create New World: both on.
	m.title.show_page("multiplayer")
	m.title.new_world_to_host()
	m.title.back()
	var id3: String = m.title.create_from_form("Alone Sky", "4323", 1)
	t.check(m.playing and m.net == null and m.world_id == id3 and _sky(m.sim) == "sun on, weather on", "Create New World has both (%s)" % _sky(m.sim))
	m.quit_to_title()
	_end(m, was)

## The way tools/host/HOST.md gives to turn both on in a hosted world: open it in the game, /sun on, /weather on, save,
## host it again (in the game, or on the server). Once with the switch still waiting for the dawn, once with both running.
func scene_test_mp_host_new_world_sky_turned_on(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _new_main(t, "sky_on")
	var id := _create_to_names(t, m, "Host Sky On", "4321")
	t.check(m.title.names_continue() and m.net != null, "hosting")
	if m.net == null:
		_end(m, was)
		return
	m.net.log_lines = false
	m.quit_to_title()
	t.check(_serve(t, m, id) == "sun off, weather off", "the server runs it with the plain sky")
	t.check(m.play_world(id) and m.net == null, "opened in the game")
	m.sim.paused = false
	m.sim.step()   # past tick 0: that is a weather epoch boundary (WD.EPOCH), where /weather on starts at once
	for line in ["/sun on", "/weather on"]:
		m.console.submit(line)
	for i in 3:
		m.sim.step()
	t.check(_sky(m.sim) == "sun coming, weather coming", "both are asked for (%s)" % _sky(m.sim))
	m.quit_to_title()
	t.check(_serve(t, m, id) == "sun coming, weather coming", "the server takes over the waiting switches")
	t.check(m.play_world(id), "opened again")
	m.sim.paused = false
	for i in Defs.DAY_TICKS * 2:
		if m.sim.sun_on and m.sim.weather_on:
			break
		m.sim.step()
	t.check(_sky(m.sim) == "sun on, weather on", "both came on within two days (%s)" % _sky(m.sim))
	m.quit_to_title()
	t.check(_serve(t, m, id) == "sun on, weather on", "the server runs it with both on")
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	t.check(m.title.host_selected() and m.net != null and _sky(m.sim) == "sun on, weather on", "and so does Host in the game (%s)" % _sky(m.sim))
	_end(m, was)

## World id run by a dedicated server for a moment (m is on its title): the sky it has there.
func _serve(t, m, id: String) -> String:
	var srv = load("res://game/main.gd").new()
	srv.save_dir = m.save_dir
	srv.worlds_dir = m.worlds_dir
	srv.mp_key = KEY
	srv.server_argv = ["--server", id, "--port=%d" % free_port()]
	srv.server_quit = func(_code: int): pass
	t.root.add_child(srv)
	var s = srv.server
	var out := "no server"
	if s != null and s.state == "ready" and s.sim != null:
		out = _sky(s.sim)
	if s != null and s.net != null:
		s.net.log_lines = false
	t.root.remove_child(srv)
	srv.free()
	return out

func scene_test_mp_host_new_world_port_busy_says_why(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _new_main(t, "busy")
	var blocker := TCPServer.new()
	t.check(blocker.listen(m.host_port, "127.0.0.1") == OK, "test setup: hold port %d" % m.host_port)
	var id := _create_to_names(t, m, "Busy World", "99")
	m.title.names_continue()
	t.check(m.net == null and not m.playing and m.title.visible, "a busy port hosts nothing and opens nothing")
	t.check(m.title.current_page() == "names", "still on the names page")
	var note: String = m.title._names_note.text
	t.check(note.contains("busy") and note.contains(str(m.host_port)), "the names page says the port is busy: '%s'" % note)
	t.check(not m.title._continue_btn.disabled, "Continue can be pressed again")
	t.check(m.title._host_label.visible and m.title._host_label.text == note, "the Multiplayer page's Host column says it too")
	blocker.stop()
	t.check(m.title.names_continue() and m.net != null and String(m.net.role) == "host", "Continue again hosts once the port is free")
	t.check(m.world_store.has_save(id), "and the world was saved")
	_end(m, was)

func scene_test_mp_host_broken_world_says_why(t) -> void:
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _new_main(t, "broken")
	var meta: Dictionary = m.world_store.create_world("Broken", 5, 1, "Rotten")
	var id := String(meta.id)
	for f in ["world.json", "mp.json"]:   # a save that will not load, hosted before (hosts from the Multiplayer page)
		var fa := FileAccess.open(m.world_store.world_dir(id) + f, FileAccess.WRITE)
		fa.store_string("{not json" if f == "world.json" else "{}")
		fa = null
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	m.title.host_selected()
	t.check(m.net == null and not m.playing and m.title.current_page() == "multiplayer", "a broken world is not hosted")
	var line: String = m.title._host_label.text
	t.check(m.title._host_label.visible and line.begins_with("Could not open this world"), "the Host column says why: '%s'" % line)
	m.title.show_page("home")
	m.title.show_page("multiplayer")
	t.check(not m.title._host_label.visible, "the line clears when the page opens again")
	_end(m, was)
