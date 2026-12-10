extends RefCounted
## Lane prewarm (2026-12-10): game/prewarm.gd (the Build screen and the map drawn at 1% for 2 frames after a world
## loads, then put back), the badge's zoom over the map, the UI sounds for refused actions and Q, and the server this
## game started being stopped after Save & Quit to Title (window closed from the title, or another world started).
## Not testable headless: the shader compile itself (nothing is drawn on the headless display; tools/perf/
## cloud_spike.sh measures it on llvmpipe), the frame count (Engine.get_frames_drawn does not move here: finish() is
## called by hand), the real window close notification and a real second process.

const Prewarm = preload("res://game/prewarm.gd")
const Session = preload("res://net/session.gd")
const Contract = preload("res://ui/contract.gd")
const Defs = preload("res://sim/defs.gd")
const WorldLock = preload("res://game/world_lock.gd")
const ServerMain = preload("res://game/server_main.gd")
const App = preload("res://tests/test_server_app.gd")

func _main(t, tag: String):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	m.save_dir = t.tmp_dir + "prewarm_saves_%s/" % tag
	m.worlds_dir = t.tmp_dir + "prewarm_worlds_%s/" % tag
	t.root.add_child(m)
	m.settings.path = t.tmp_dir + "prewarm_%s.cfg" % tag
	return m

static func _tone() -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 22050
	var d := PackedByteArray()
	d.resize(22050 * 2)
	w.data = d
	return w

static func _quiet(m) -> void:
	for p in m.sfx.all_players():
		p.stop()
	m.sfx._last_ms.clear()

static func _start(m):
	Prewarm.done = false
	Prewarm.force = true
	var n0: int = m.get_child_count()
	m.prewarm()
	Prewarm.force = false
	return m.get_child(m.get_child_count() - 1) if m.get_child_count() > n0 else null

func scene_test_prewarm_shows_both_screens_then_restores(t) -> void:
	var m = _main(t, "show")
	var bm = m.build_mode
	var root: Control = bm.ui.get_child(0)
	t.check(not bm.ui.visible and not m.map_view.visible, "before: no Build screen, no map")
	Prewarm.done = false
	t.check(not Prewarm.wanted(), "never on the headless display unless forced")
	var p = _start(m)
	t.check(p != null and p.get_script() == Prewarm, "main.prewarm() added the Prewarm node")
	if p == null:
		m.queue_free()
		return
	t.check(bm.ui.visible and is_equal_approx(root.modulate.a, Prewarm.ALPHA), "Build screen drawn at 1%% (a %.3f)" % root.modulate.a)
	t.check(not bm.is_active(), "Build mode is not entered (view only)")
	t.check(m.map_view.visible and is_equal_approx(m.map_view.modulate.a, Prewarm.ALPHA), "map drawn at 1%")
	t.check(m.map_view.sim == m.sim, "the map shows this world")
	m._process(0.016)
	t.check(m.world_root.visible, "the world keeps drawing under the 1% map")
	t.check(is_equal_approx(m.badge_zoom(), float(m.zoom)), "the badge keeps the world zoom under the 1% map")
	t.check(not Prewarm.wanted(), "once per process")
	p.finish()
	t.check(not bm.ui.visible and is_equal_approx(root.modulate.a, 1.0), "Build screen put back (hidden, full alpha)")
	t.check(not m.map_view.visible and is_equal_approx(m.map_view.modulate.a, 1.0), "map put back (closed, full alpha)")
	t.check(m.world_root.visible and not m._world_under_map, "world shown, no slide state left")
	p.queue_free()
	Prewarm.done = false
	m.queue_free()

func scene_test_prewarm_player_open_wins(t) -> void:
	var m = _main(t, "player")
	var p = _start(m)
	if p == null:
		t.check(false, "no Prewarm node")
		m.queue_free()
		return
	m.open_map()   # the player's M inside the prewarm frames
	t.check(m.map_view.visible and is_equal_approx(m.map_view.modulate.a, 1.0), "the player's map is at full alpha")
	p.finish()
	t.check(m.map_view.visible, "the restore leaves the player's map open")
	m.close_map()
	# freed early (a quit inside the frames): _exit_tree restores
	var p2 = _start(m)
	if p2 != null:
		var root: Control = m.build_mode.ui.get_child(0)
		m.remove_child(p2)
		p2.free()
		t.check(not m.build_mode.ui.visible and is_equal_approx(root.modulate.a, 1.0), "freed early: Build screen put back")
		t.check(not m.map_view.visible and is_equal_approx(m.map_view.modulate.a, 1.0), "freed early: map put back")
	Prewarm.done = false
	m.queue_free()

func scene_test_prewarm_badge_zoom_over_map(t) -> void:
	var m = _main(t, "badge")
	t.check(is_equal_approx(m.badge_zoom(), float(m.zoom)), "world: the camera zoom (%s)" % m.zoom)
	m.open_map()
	m._update_hud()
	var mz: float = m.map_view.zoom_readout()
	t.check(is_equal_approx(m.badge_zoom(), mz), "map up: the map's zoom %s (world %s)" % [mz, m.zoom])
	t.check(m.status_text(false, 1, m.badge_zoom()).ends_with("Zoom 3x"), "the map opens at 3 px per tile: 'Zoom 3x'")
	m.map_view.zoom_at(m.map_view.size * 0.5, -1)
	t.check(is_equal_approx(m.badge_zoom(), m.map_view.ppt) and m.badge_zoom() < mz, "map zoomed out: the badge follows")
	m.close_map()
	t.check(is_equal_approx(m.badge_zoom(), float(m.zoom)), "map closed: the world zoom again")
	m.queue_free()

func scene_test_prewarm_ui_sounds(t) -> void:
	var m = _main(t, "sfx")
	for id: String in ["ui_click", "ui_deny"]:
		m.sfx._streams[id] = _tone()
	m.set_hand("campfire")
	_quiet(m)
	var n0: int = m.sfx.played
	m.stow_hand()
	t.check(m.sfx.played == n0 + 1 and m.sfx.last_id == "ui_click", "Q stows the building: a click (%s)" % m.sfx.last_id)
	_quiet(m)
	m.stow_hand()
	t.check(m.sfx.played == n0 + 1, "Q with an empty hand: silent")
	var locked := -1
	for i in m.menus.entries.size():
		if not m.menus.is_unlocked(i):
			locked = i
			break
	if locked >= 0:
		_quiet(m)
		m.press_menu(locked)
		t.check(m.sfx.last_id == "ui_deny", "a locked menu key: deny (%s)" % m.sfx.last_id)
	_quiet(m)
	m.take_screenshot()   # headless: "Screenshot needs a window"
	t.check(m.sfx.last_id == "ui_deny", "a refused screenshot: deny (%s)" % m.sfx.last_id)
	m.queue_free()

## Run as server, play, Save & Quit to Title (the session closes), then `leave` (close the window from the title, or
## start another world): the server this game started saves and exits 0.
func _server_left(t, tag: String, leave: Callable) -> void:
	WorldLock.own_pid = 0
	var was: int = Session.mp_ui
	Session.mp_ui = 1
	var dir: String = App._tmp(t) + "prewarm_srv_%s/" % tag
	var m = App._game(t, dir)
	var id := String(m.world_store.create_world("Prewarm " + tag, 7533, Defs.Difficulty.CHILL, "").get("id", ""))
	var holder: Array = []
	m.server_spawn = func(_exe: String, args: Array) -> int:
		holder.append(App._server(t, dir, args.slice(args.find("--") + 1)))
		return 778
	var quits: Array = []
	m.game_quit = func() -> void: quits.append(1)
	m.title.show_page("multiplayer")
	m.title.select_host(id)
	m.title.server_selected()
	m.title._join_name.text = "Hosty"
	m.title._name_changed("Hosty")
	m.title.names_continue()
	if holder.size() != 1 or holder[0].server == null or holder[0].server.net == null:
		t.check(false, "%s: the server did not start" % tag)
		for x in holder:
			App._drop_server(t, x)
		App._end(m, was)
		return
	var srv = holder[0].server
	srv.net.log_lines = false
	srv.net.ls.pace = false
	if m.net != null:
		m.net.log_lines = false
	App._pump(func(): return [srv.net, m.net], func(): return m.playing or m._srv_pid == 0, 15000)
	t.check(m.playing and m._srv_own == 778, "%s: playing on the server it started" % tag)
	if m.playing:
		m.quit_to_title()
		t.check(not m.playing and m.net == null, "%s: Save & Quit to Title closed the session" % tag)
		t.check(not m._stop_own_server(), "%s: no session left to ask through (the old gap)" % tag)
		t.check(srv.state != "done", "%s: the server still runs" % tag)
		leave.call(m)
		t.check(m._stopper != null, "%s: a stop is under way" % tag)
		App._pump(func(): return [srv.net, m._stopper], func(): return srv.state == "done" and m._stopper == null, 10000,
			func(): srv._process(0.0); m._stop_watch())
		t.check(srv.state == "done" and srv.exit_code == ServerMain.EXIT_OK and srv.save_error == "",
			"%s: the server saved and quit 0 (state %s, exit %d)" % [tag, srv.state, srv.exit_code])
		t.check(m._srv_own == 0 and m._stopper == null, "%s: nothing left to stop" % tag)
		t.check(WorldLock.read(m.world_store.world_dir(id)).is_empty(), "%s: the server let the world go" % tag)
		if tag == "close":
			t.check(quits.size() == 1, "%s: the game quit once the stop went out (%d)" % [tag, quits.size()])
		else:
			t.check(quits.is_empty(), "%s: another world never quits the game" % tag)
	App._drop_server(t, holder[0])
	App._end(m, was)

func scene_test_prewarm_title_close_stops_own_server(t) -> void:
	_server_left(t, "close", func(m) -> void: m._leave_on_close())

func scene_test_prewarm_other_world_stops_own_server(t) -> void:
	_server_left(t, "other", func(m) -> void:
		m._stop_other_server(m._srv_own_world)   # the same world: joined again, never stopped
		t.check(m._stopper == null, "other: the same world does not stop it")
		var id2 := String(m.world_store.create_world("Prewarm other 2", 7534, Defs.Difficulty.CHILL, "").get("id", ""))
		m._on_new_world(id2))
