extends RefCounted
## Lane server-mode step 0 (2026-12-10, qa-mp Finding 1): Multiplayer > New World to Host > Create > names > Continue
## on a fresh profile must land the world, save it and host it, and every hosting failure must say why on the page the
## player is looking at. Scene tests on a real main with its real title (the old tests/test_mp_title.gd check only saw
## the signal fire). Uses only user://test_tmp/<pid>/mp_host_new*/ and a test key: never the player's key or name.

const Session = preload("res://net/session.gd")
const Contract = preload("res://ui/contract.gd")
const Sim = preload("res://sim/sim.gd")

const KEY := "c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00c0ffee00"

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

## A port nobody listens on (never the game's own 41730: a real game on the runner must not matter). From 29790 up: the
## first test closes its host and hosts again on the same port, and Linux hands any port from 32768 up to whatever socket
## asks for one (tests/net_ports.gd). On 41790 another socket got it in between once (full suite 20261224-055108: the
## port was free when the game asked, "Already in use" when it listened a moment later).
static func free_port(from := 29790) -> int:
	for p in range(from, from + 200):
		if Session.port_problem(p) == "":
			return p
	return -1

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
