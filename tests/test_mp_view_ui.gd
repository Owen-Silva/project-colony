extends RefCounted
## MP-VIEW lane 7c (2026-12-09): game/main.gd's side of the MP-UI hand-offs (handoffs/mp-ui-to-mpview.md items 1-8, 10)
## and the --me=K debug flag setting Contract.me_override (lead answer, handoffs/mpview-to-mpui.md item 2).
## Scene tests on a real main (the tests/test_mp_view.gd pattern). Every test resets Contract.me_override = -1 and
## unbinds Contract's session before it returns; Session.mp_ui is restored.

const Sim = preload("res://sim/sim.gd")
const Session = preload("res://net/session.gd")
const NetPorts = preload("res://tests/net_ports.gd")
const Contract = preload("res://ui/contract.gd")
const TitleMenu = preload("res://ui/title_menu.gd")

const SCENE_SEED := 4242

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "mpviewui_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	m.host_port = NetPorts.own_port()   # never the game's own 41730
	return m

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

static func _mp_sim(n: int, sd := SCENE_SEED):
	var s = Sim.new()
	s.new_game(sd)
	load("res://game/main.gd").add_debug_players(s, n)
	return s

## A stand-in for net/session.gd: only what main and the HUD read outside _process (role, my_pid, close(), players_info()).
static func _fake_net(role: String, pid: int):
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar role := \"\"\nvar my_pid := -1\nvar alpha := 1.0\nvar ls = null\nvar closed := 0\nfunc close() -> void:\n\tclosed += 1\n\trole = \"\"\nfunc players_info() -> Array:\n\treturn []\n"
	gs.reload()
	var n = Node.new()
	n.set_script(gs)
	n.role = role
	n.my_pid = pid
	return n

static func _reset() -> void:
	Contract.me_override = -1
	Contract.unbind_net()

static func _name_file() -> String:
	var np := Session.name_path()
	return FileAccess.get_file_as_string(np) if FileAccess.file_exists(np) else "<none>"

# --- item 1: main.me = the session's pid, the same one Contract reads ------------------------------------------------

func scene_test_mp_view_ui_me_is_contract_pid(t) -> void:
	_reset()
	var m = _new_main(t)
	var s = _mp_sim(3)
	var fake = _fake_net("client", 1)
	m.net = fake
	m._attach(s)
	t.check(m.me == 1, "a client with net.my_pid 1 views as player 1: %d" % m.me)
	t.check(Contract.session() == fake, "_pick_me binds Contract to main's session")
	t.check(Contract.me_pid() == 1 and Contract.me(s) == 1, "Contract agrees with main.me: %d / %d" % [Contract.me_pid(), Contract.me(s)])
	m.net = null
	fake.free()
	_reset()
	m._attach(s)
	t.check(m.me == 0 and Contract.me_pid() == 0, "no session, no flag: me 0 again (%d / %d)" % [m.me, Contract.me_pid()])
	m.queue_free()
	_reset()

# --- items 2, 3, 6, 7: hosting takes the title's civ and PvP choice, binds Contract, and closing unbinds ---------------

func scene_test_mp_view_ui_host_civ_pvp_bind(t) -> void:
	_reset()
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var m = _new_main(t)
	t.check(m.host_pvp == true and m.title.host_pvp == true, "PvP defaults ON (main %s, title %s)" % [m.host_pvp, m.title.host_pvp])
	t.check(String(m.title.host_civ) == "", "the title's civ defaults to '' (= Session.default_civ)")
	var meta: Dictionary = m.world_store.create_world("Host Test", m.sim.seed, 1, "Tessan")
	m._enter_world(meta.id, meta)
	t.check(m.save_world() == "", "save_world for the host test failed")
	m.title.host_civ = "Test Civ"
	m.title.host_pvp = false
	m.host_world(meta.id)
	if m.net == null:
		t.check(false, "host_world did not host (port %d busy?): toast '%s'" % [m.host_port, m.hud._toast])
	else:
		m.net.log_lines = false
		t.check(String(m.net.role) == "host", "hosting: role '%s'" % m.net.role)
		t.check(String(m.net.my_civ) == "Test Civ", "the host's civ is the title's: '%s'" % m.net.my_civ)
		t.check(m.host_pvp == false, "main keeps the title's PvP choice (off)")
		t.check(Contract.session() == m.net, "host_world binds Contract to the new session")
		m._net_close()
		t.check(m.net == null and Contract.session() == null, "_net_close unbinds Contract (hand-off 7)")
	# No civ chosen: the default for the saved name.
	m.title.host_civ = ""
	m.title.host_pvp = true
	m.host_world(meta.id)
	if m.net == null:
		t.check(false, "second host_world did not host: toast '%s'" % m.hud._toast)
	else:
		m.net.log_lines = false
		var want: String = Session.default_civ(Session.saved_name("Host"))
		t.check(String(m.net.my_civ) == want, "no title civ -> default '%s': '%s'" % [want, m.net.my_civ])
		t.check(m.host_pvp == true, "PvP back on")
		m._net_close()
	m.world_store.delete_world(meta.id)
	Session.mp_ui = was
	m.queue_free()
	_reset()

# --- items 6, 7: attached binds, close unbinds (with a stand-in session) ---------------------------------------------

func scene_test_mp_view_ui_attached_binds_close_unbinds(t) -> void:
	_reset()
	var m = _new_main(t)
	var s = _mp_sim(2)
	m._attach(s)
	var fake = _fake_net("client", 1)
	m.net = fake
	t.check(Contract.session() == null, "nothing bound before attached")
	m._net_attached(s, false)   # a re-attach (someone joined): no _enter_world
	t.check(Contract.session() == fake, "_net_attached binds Contract (hand-off 6)")
	t.check(m.me == 1, "the attach re-picks me from the session: %d" % m.me)
	m._net_close()
	t.check(m.net == null, "_net_close drops the session")
	t.check(fake.closed == 1, "_net_close closes the session once: %d" % fake.closed)
	t.check(Contract.session() == null and Contract.me_pid() == 0, "_net_close unbinds Contract (hand-off 7)")
	m.queue_free()
	_reset()

## first-hour job 6: the first join of a friend's world says how far from his own landing place he can build, later
## joins don't. Red without the `join_told` branch in main.gd `_net_attached`.
func scene_test_mp_view_ui_first_join_tells_the_land_rule(t) -> void:
	_reset()
	var m = _new_main(t)
	m.settings.path = _tmp(t) + "join_settings.cfg"
	m.settings.join_told = false
	m.net = _fake_net("client", 1)
	m._net_attached(_mp_sim(2), true)
	t.check(m.hud._toast == "Joined %s. You can build within %d tiles of your own landing place." % [m.planet_name, load("res://sim/defs.gd").COLONY_RADIUS], "the first join: '%s'" % m.hud._toast)
	var again = load("res://ui/settings.gd").new()
	again.path = m.settings.path
	again.load_cfg()
	t.check(again.join_told, "remembered in the settings")
	m._net_attached(_mp_sim(2), true)
	t.check(m.hud._toast == "Joined %s" % m.planet_name, "the second join: '%s'" % m.hud._toast)
	m._net_close()
	m.queue_free()
	_reset()

# --- items 4, 5, 8 (real join): role is "client" at once; the watcher keeps it on Multiplayer, ends it off it ---------

func scene_test_mp_view_ui_join_starts_as_client_and_survives_watch(t) -> void:
	_reset()
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var env_was := OS.get_environment("COLONY_MP_URL")
	OS.set_environment("COLONY_MP_URL", "ws://127.0.0.1:9")   # nothing listens: the join stays pending, no network
	var m = _new_main(t)
	m.playing = false                 # on the title, as a real join (the watcher stops once a world is playing)
	m.title.visible = true
	m.title.show_page("multiplayer")
	t.check(m.title.current_page() == "multiplayer", "title on Multiplayer: '%s'" % m.title.current_page())
	var name_before := _name_file()
	m.join_world("ABCD2345", TitleMenu.PLACEHOLDER_NAME)
	t.check(m.net != null, "join_world keeps the session in `net` synchronously (hand-off 5)")
	if m.net != null:
		m.net.log_lines = false
		t.check(String(m.net.role) == "client", "role is 'client' from the moment the join starts: '%s'" % m.net.role)
		t.check(get_tree_connected(m), "the join watcher is connected")
		var n0 = m.net
		m._join_watch()
		t.check(m.net == n0 and String(n0.role) == "client", "a just-started join survives a watch tick on Multiplayer")
		t.check(get_tree_connected(m), "still watching after the tick")
		m.title.show_page("home")
		m._join_watch()
		t.check(m.net == null, "leaving Multiplayer for home ends the pending join (hand-off 8)")
		t.check(not get_tree_connected(m), "the watcher disconnected itself")
		t.check(Contract.session() == null, "the ended join leaves Contract unbound")
	t.check(_name_file() == name_before, "the placeholder name is never saved (hand-off 4)")
	m._unwatch_join()
	m._net_close()
	m.title.visible = false
	if env_was == "":
		OS.unset_environment("COLONY_MP_URL")
	else:
		OS.set_environment("COLONY_MP_URL", env_was)
	Session.mp_ui = was
	m.queue_free()
	_reset()

static func get_tree_connected(m) -> bool:
	return m.get_tree().process_frame.is_connected(m._join_watch)

# --- item 8 (stand-in session): each way the watcher ends or keeps a pending join -----------------------------------

func scene_test_mp_view_ui_join_watch_cases(t) -> void:
	_reset()
	var was: int = Session.mp_ui
	Session.mp_ui = 1                 # the title builds the Multiplayer and Names pages
	var m = _new_main(t)
	m.playing = false
	m.title.visible = true
	# On Multiplayer (and its Names step): kept.
	var fake = _fake_net("client", -1)
	m.net = fake
	m._watch_join()
	m.title.show_page("multiplayer")
	t.check(m.title.current_page() == "multiplayer", "title on Multiplayer: '%s'" % m.title.current_page())
	m._join_watch()
	t.check(m.net == fake and fake.closed == 0, "pending join on Multiplayer is kept")
	m.title.show_page("names")
	if m.title.current_page() == "names":
		m._join_watch()
		t.check(m.net == fake and fake.closed == 0, "pending join on the Names step is kept")
	# Title hidden (a world over it): kept.
	m.title.show_page("worlds")
	m.title.visible = false
	m._join_watch()
	t.check(m.net == fake and fake.closed == 0, "title hidden: the watcher leaves the join alone")
	# Title back home: closed.
	m.title.visible = true
	m.title.show_page("home")
	m._join_watch()
	t.check(m.net == null and fake.closed == 1, "Back to home closes the join (closed %d)" % fake.closed)
	t.check(not get_tree_connected(m), "and unwatches")
	# Role "" (the title's Names Back closed it): main frees it too.
	var f2 = _fake_net("", -1)
	m.net = f2
	m._watch_join()
	m.title.show_page("multiplayer")
	m._join_watch()
	t.check(m.net == null, "a session whose role is no longer 'client' is closed by main")
	t.check(not get_tree_connected(m), "and unwatched")
	# Playing (the world opened): unwatched, the session kept.
	var f3 = _fake_net("client", 1)
	m.net = f3
	m._watch_join()
	m.playing = true
	m.title.show_page("home")
	m._join_watch()
	t.check(m.net == f3 and f3.closed == 0, "in a world the watcher never closes the session")
	t.check(not get_tree_connected(m), "the watcher stops once playing")
	# No session: unwatched.
	m.net = null
	m.playing = false
	m._watch_join()
	m._join_watch()
	t.check(not get_tree_connected(m), "no session: the watcher stops")
	m.title.visible = false
	f3.free()
	Session.mp_ui = was
	m.queue_free()
	_reset()

# --- item 10: the toast shows MY newest event; single player unchanged ----------------------------------------------

func scene_test_mp_view_ui_toast_mine_in_session(t) -> void:
	_reset()
	var m = _new_main(t)
	var s = _mp_sim(2)
	var fake = _fake_net("client", 1)
	m.net = fake
	m._attach(s)
	t.check(m.me == 1, "session pid 1 -> me 1: %d" % m.me)
	s.events.clear()
	s.event_to.clear()
	s.events.append("for one")
	s.event_to.append(1)
	s.events.append("for zero")
	s.event_to.append(0)
	m.hud._toast_until = 0
	m._update_hud()
	t.check(m.hud.news_waiting().is_empty(), "nor does player 0's wait: %s" % [m.hud.news_waiting()])
	t.check(m.hud._toast == "for one", "client pid 1 toasts its own newest, not player 0's: '%s'" % m.hud._toast)
	m.net = null
	fake.free()
	_reset()
	# Single player: every event, whatever event_to says (one player), one after the other (lane news-said).
	var sp = Sim.new()
	sp.new_game(SCENE_SEED)
	m._attach(sp)
	sp.events.clear()
	sp.event_to.clear()
	sp.events.append("older")
	sp.events.append("newest")
	m.hud._toast_until = 0
	m._update_hud()
	t.check(m.hud._toast == "older", "single player: the older event first: '%s'" % m.hud._toast)
	m.hud._toast_from -= 1200
	m._update_hud()
	t.check(m.hud._toast == "newest", "then the newest: '%s'" % m.hud._toast)
	m.queue_free()
	_reset()

# --- lead answer to MP-UI item 2: --me=K sets Contract.me_override; no flag leaves it alone ---------------------------

func scene_test_mp_view_ui_me_flag_sets_override(t) -> void:
	_reset()
	var m = _new_main(t)
	var s = _mp_sim(3)
	t.check(String(m.me_flag) == "", "the suite runs with no --me flag")
	m._attach(s)
	t.check(Contract.me_override == -1 and m.me == 0, "no flag: override untouched (%d), me 0" % Contract.me_override)
	m.me_flag = "1"
	m._attach(s)
	t.check(m.me == 1 and Contract.me_override == 1, "--me=1: me 1, override 1 (%d / %d)" % [m.me, Contract.me_override])
	t.check(Contract.me(s) == 1, "the HUD's Contract.me() reads the viewed player: %d" % Contract.me(s))
	m.me_flag = "9"
	m._attach(s)
	t.check(m.me == 2 and Contract.me_override == 2, "a flag past the players clamps both: %d / %d" % [m.me, Contract.me_override])
	_reset()
	m.me_flag = ""
	var sp = Sim.new()
	sp.new_game(SCENE_SEED)
	m._attach(sp)
	t.check(m.me == 0 and Contract.me_override == -1, "single player, no flag: unchanged (%d / %d)" % [m.me, Contract.me_override])
	m.queue_free()
	_reset()

## Lane letters-int: a hero name plate never prints over a waypoint pin or its name/distance ("Sam" sat on Home's
## "2 t" when Sam stood on the Home pin, close_1x_2560x1440). ColonyView.plate_spot moves it right, else left, else up.
func test_name_plate_keeps_off_waypoint_marks(t) -> void:
	var CV = load("res://game/colony_view.gd")
	var pin := Rect2(1258, 600, 44, 64)
	var name_box := Rect2(1228, 560, 104, 30)
	var dist := Rect2(1250, 668, 60, 30)
	var marks := [pin, name_box, dist]
	var clear := Rect2(400, 400, 80, 34)
	t.check(CV.plate_spot(clear, marks, 4.0) == Vector2.ZERO, "a plate clear of every mark stays put")
	var plate := Rect2(1240, 636, 80, 34)        # over the pin's foot and the distance
	var off: Vector2 = CV.plate_spot(plate, marks, 4.0)
	var moved := Rect2(plate.position + off, plate.size)
	var hits := 0
	for m: Rect2 in marks:
		if m.intersects(moved):
			hits += 1
	t.check(hits == 0 and off.y == 0.0 and moved.position.x >= dist.end.x, "moved right of the pin + distance: %s" % [moved])
	# Right side blocked by another marker: goes left.
	var marks2 := marks + [Rect2(1325, 620, 200, 80)]
	var off2: Vector2 = CV.plate_spot(plate, marks2, 4.0)
	var m2 := Rect2(plate.position + off2, plate.size)
	var hits2 := 0
	for m: Rect2 in marks2:
		if m.intersects(m2):
			hits2 += 1
	t.check(hits2 == 0 and m2.end.x <= pin.position.x, "right blocked = left: %s" % [m2])
	t.check(CV.plate_spot(plate, [], 4.0) == Vector2.ZERO, "no markers = no move")
