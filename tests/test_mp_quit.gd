extends RefCounted
## Lane mp-quit (2026-12-10): Esc > Save & Quit to Title in a multiplayer world, through the pause menu's own button.
## A guest (net role "client") saves nothing and lands on the title with the session gone; a host saves the world and
## closes its session (the listening port too). Auto-discovered by tests/run_tests.gd. Headless-safe: no real input,
## the host listens on an OS-picked loopback port (tests/net_ports.gd). Files only under user://test_tmp/<pid>/.

const Defs = preload("res://sim/defs.gd")
const Session = preload("res://net/session.gd")
const WorldStore = preload("res://game/world_store.gd")
const NetPorts = preload("res://tests/net_ports.gd")

var TMP := "user://test_tmp/%d/" % OS.get_process_id()
var ROOT := TMP + "worlds_test_mp_quit/"
var SAVES := TMP + "saves_test_mp_quit/"

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(TMP)

static func _tick_of(path: String) -> int:
	var d = JSON.parse_string(FileAccess.get_file_as_string(path))
	return int(d["sim"]["tick"]) if d is Dictionary and d.get("sim") is Dictionary else -1

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.save_dir = SAVES
	m.worlds_dir = ROOT
	m.quick_path = SAVES + "quick.json"
	if DirAccess.dir_exists_absolute(ROOT):
		WorldStore._remove_tree(ROOT)
	t.root.add_child(m)
	return m

## The pause menu's quit button (ui/hud.gd QuitButton: "Save & Quit to Title", a guest's "Leave"), or null.
static func _quit_button(m) -> Button:
	for b in m.hud.find_children("QuitButton", "Button", true, false):
		return b as Button
	return null

static func _toast(m) -> String:
	var v = m.hud.get("_toast")
	return String(v) if v != null else ""

func scene_test_mp_quit_guest_saves_nothing_and_leaves(t) -> void:
	var m = _new_main(t)
	var id: String = m.title.create_from_form("MP quit guest", "7", Defs.Difficulty.CHILL)
	t.check(m.playing and id != "", "setup: Create New World did not start a world")
	var wjson: String = m.world_store.world_dir(id) + "world.json"
	var t_create := _tick_of(wjson)
	for i in 20:
		m.sim.step()
	t.check(m.sim.tick > t_create, "setup: the sim did not advance (%d -> %d)" % [t_create, m.sim.tick])
	var s = Session.new()
	s.log_lines = false
	s.role = "client"                        # a guest in a friend's world (no socket needed for the quit path)
	m.add_child(s)
	m.net = s
	m.open_menu()
	t.check(m.hud.menu_open(), "Esc menu did not open for the guest")
	var b := _quit_button(m)
	t.check(b != null and b.text == "Leave", "the guest's pause menu says Leave ('%s')" % (b.text if b != null else "none"))
	t.check(not m.hud.stop_leave_btn.visible, "a guest has no Stop server & Leave")
	if b != null:
		b.pressed.emit()
	t.check(not m.playing, "guest still playing after Save & Quit")
	t.check(m.title.visible, "guest Save & Quit did not open the title")
	t.check(m.net == null, "guest session still set after Save & Quit")
	t.check(not m.hud.menu_open(), "pause menu still open on the title")
	t.check(_tick_of(wjson) == t_create, "a guest saved the world: world.json tick %d, created at %d" % [_tick_of(wjson), t_create])
	t.check(not _toast(m).contains("Autosaved") and not _toast(m).begins_with("Save failed"), "guest toast: '%s'" % _toast(m))
	m.queue_free()
	WorldStore._remove_tree(ROOT)

func scene_test_mp_quit_host_saves_and_closes_session(t) -> void:
	var m = _new_main(t)
	var id: String = m.title.create_from_form("MP quit host", "7", Defs.Difficulty.CHILL)
	t.check(m.playing and id != "", "setup: Create New World did not start a world")
	var wjson: String = m.world_store.world_dir(id) + "world.json"
	for i in 20:
		m.sim.step()
	var s = Session.new()
	s.log_lines = false
	s.key_override = "mp-quit-host-key-0123456789"
	m.add_child(s)
	m.net = s
	var err: String = NetPorts.start_host(s, m.sim, "Owen")
	t.check(err == "", "host did not start: %s" % err)
	t.check(String(s.role) == "host" and String(s.code) != "", "host session not hosting: role '%s' code '%s'" % [s.role, s.code])
	var q_tick: int = m.sim.tick
	t.check(q_tick > 0, "setup: the sim did not advance")
	m.open_menu()
	t.check(m.hud.menu_open(), "Esc menu did not open for the host")
	var b := _quit_button(m)
	t.check(b != null and b.text == "Save & Quit to Title", "the host keeps Save & Quit to Title ('%s')" % (b.text if b != null else "none"))
	t.check(m.quit_players() == 0, "nobody else is in: no question first (%d)" % m.quit_players())
	if b != null:
		b.pressed.emit()
	t.check(not m.mp_confirm.is_open(), "no 'players are in this world' question with nobody else in")
	t.check(not m.playing and m.title.visible, "host Save & Quit did not return to the title (playing %s)" % m.playing)
	t.check(_tick_of(wjson) == q_tick, "host Save & Quit wrote tick %d, quit at %d" % [_tick_of(wjson), q_tick])
	t.check(m.net == null, "host session still set after Save & Quit")
	if is_instance_valid(s):
		t.check(String(s.role) == "" and s.get("_server") == null, "host session not closed: role '%s', server %s" % [s.role, s.get("_server")])
	m.queue_free()
	WorldStore._remove_tree(ROOT)

## join-wait: the answers were 22 px high on a phone, too small for a finger. The desktop's are as they were.
func scene_test_mp_confirm_buttons_fit_a_finger(t) -> void:
	var GT = load("res://ui/game_theme.gd")
	var keep: int = GT.ui_scale
	for vp: Vector2i in [Vector2i(393, 852), Vector2i(320, 640), Vector2i(1280, 720), Vector2i(1920, 1080)]:
		var sv := SubViewport.new()
		sv.size = vp
		t.root.add_child(sv)
		var c = load("res://ui/mp_confirm.gd").new()
		sv.add_child(c)
		c.ask("2 players are in this world.", "Quitting saves and closes it for everyone.", "Save & Quit", "Cancel", Callable(), Callable())
		c.panel.get_node("ThemeScaler")._check()
		var k: int = GT.scale_for(Vector2(vp))
		for b: Button in [c.yes_btn, c.no_btn]:
			var h: float = b.get_combined_minimum_size().y
			if k == 1:
				t.check(h >= 24.0, "%s: '%s' is %.0f px high" % [vp, b.text, h])
			else:
				t.check(b.custom_minimum_size == Vector2(110, 22) * k, "%s: '%s' as before: %s" % [vp, b.text, b.custom_minimum_size])
		t.check(c.panel.get_combined_minimum_size().x <= vp.x, "%s: the question fits (%s)" % [vp, c.panel.get_combined_minimum_size()])
		sv.queue_free()
	GT.ui_scale = keep
