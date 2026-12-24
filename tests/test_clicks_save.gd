extends RefCounted
## Lane v030-clicks item 12: on Hard a host whose own colony is lost keeps saving the world his friends still play in
## (autosave, closing the window, Save & Quit). A lost single player world never overwrites its last good save, and a
## guest never saves. Red before: main.gd _process / _notification / quit_to_title asked my_defeated(), not lost_alone().
## The save before an update from inside the game follows the same rule. Red before: updater.gd save_running_game asked
## sim.game_over.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const Rig = preload("res://tests/clicks_rig.gd")
const Updater = preload("res://game/updater.gd")

const VP := Vector2i(1280, 720)

## A Hard world made on the title's own form, with `n` colonies in it, 40 ticks past its creation save.
func _world(t, tag: String, n: int):
	var m = Rig.main_at(t, tag, VP, null, true)
	var id: String = m.title.create_from_form("Clicks " + tag, "7", Defs.Difficulty.HARD)
	t.check(m.playing and m.world_id == id, "%s: the world started" % tag)
	if m.landing_laws != null and m.landing_laws.is_open():
		m.landing_laws.close()
	if n > 1:
		load("res://game/main.gd").add_debug_players(m.sim, n)
		t.check(m.sim.players.size() == n, "%s: %d colonies" % [tag, m.sim.players.size()])
	Rig.steps(m, 40)
	return m

static func _path(m) -> String:
	return m.world_store.world_dir(m.world_id) + "world.json"

func _friend_as_it_was(t, m, id: String, who: String) -> void:
	var l = Sim.new()
	t.check(m.world_store.load_sim(id, l) == "" and l.players.size() == 2, "%s: the file loads with both colonies" % who)
	if l.players.size() != 2:
		return
	t.check(l.tick == m.sim.tick, "%s: saved tick %d, played to %d" % [who, l.tick, m.sim.tick])
	var a = m.sim.players[1].colony
	var b = l.players[1].colony
	t.check(b.home == a.home and b.population() == a.population() and Array(b.stock) == Array(a.stock) and b.buildings.size() == a.buildings.size(),
		"%s: the friend's colony is as it was" % who)
	t.check(not bool(l.players[1].defeated) and bool(l.players[0].defeated), "%s: only the host has fallen" % who)

func scene_test_clicks_lost_host_autosaves(t) -> void:
	var m = _world(t, "hostauto", 2)
	var before := FileAccess.get_file_as_string(_path(m))
	m.sim.game_over = true
	m._autosave_t = m.AUTOSAVE_SECONDS
	m._process(0.016)
	t.check(FileAccess.get_file_as_string(_path(m)) != before, "the autosave wrote the world")
	t.check(m._autosave_t < 1.0, "the autosave timer started again")
	t.check(m.hud_survival.game_over_panel.visible, "the lost card is still up")
	_friend_as_it_was(t, m, m.world_id, "autosave")
	Rig.done(m)

func scene_test_clicks_lost_host_save_and_quit(t) -> void:
	var m = _world(t, "hostquit", 2)
	var id: String = m.world_id
	var path := _path(m)
	var before := FileAccess.get_file_as_string(path)
	m.sim.game_over = true
	m.open_menu()
	if Rig.press(t, m, m.hud.quit_btn, "Save & Quit"):
		t.check(m.title.visible and not m.playing, "Save & Quit went to the title")
		t.check(FileAccess.get_file_as_string(path) != before, "Save & Quit wrote the world")
		_friend_as_it_was(t, m, id, "Save & Quit")
	Rig.done(m)

func scene_test_clicks_lost_host_closes_the_window(t) -> void:
	var m = _world(t, "hostclose", 2)
	m.sim.game_over = true
	t.check(m.my_defeated() and not m.lost_alone(), "a lost host with a friend is not alone")
	m._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)   # what the window's X sends
	_friend_as_it_was(t, m, m.world_id, "closing the window")
	Rig.done(m)

## The updater out of the tree: no _ready, no network.
func scene_test_clicks_updater_saves_a_lost_host(t) -> void:
	var m = _world(t, "hostupdate", 2)
	var before := FileAccess.get_file_as_string(_path(m))
	m.sim.game_over = true
	var u = Updater.new()
	t.check(u.save_running_game(m) == "", "the save before the update went well")
	u.free()
	t.check(FileAccess.get_file_as_string(_path(m)) != before, "the update saved the world first")
	_friend_as_it_was(t, m, m.world_id, "update")
	Rig.done(m)

func scene_test_clicks_updater_leaves_a_lost_world_alone(t) -> void:
	var m = _world(t, "aloneupdate", 1)
	var before := FileAccess.get_file_as_string(_path(m))
	m.sim.game_over = true
	var u = Updater.new()
	t.check(u.save_running_game(m) == "", "nothing to save is no error")
	t.check(FileAccess.get_file_as_string(_path(m)) == before, "the last good save is untouched")
	m.sim.game_over = false
	t.check(u.save_running_game(m) == "" and FileAccess.get_file_as_string(_path(m)) != before, "a living world is saved")
	u.free()
	Rig.done(m)

## The session a guest has:main reads only its role to save (the host owns the world).
class GuestNet extends RefCounted:
	var role := "client"

func scene_test_clicks_guest_never_saves(t) -> void:
	var m = _world(t, "guest", 2)
	var before := FileAccess.get_file_as_string(_path(m))
	m.net = GuestNet.new()
	m.autosave()
	t.check(m.save_world() == "" and FileAccess.get_file_as_string(_path(m)) == before, "a guest's autosave writes nothing")
	m.net = null
	Rig.done(m)

func scene_test_clicks_lost_alone_keeps_the_last_good_save(t) -> void:
	var m = _world(t, "alone", 1)
	var path := _path(m)
	var before := FileAccess.get_file_as_string(path)
	m.sim.game_over = true
	t.check(m.lost_alone(), "one colony, lost")
	m._autosave_t = m.AUTOSAVE_SECONDS
	m._process(0.016)
	t.check(FileAccess.get_file_as_string(path) == before, "no autosave over the last good save")
	m.open_menu()
	if Rig.press(t, m, m.hud.quit_btn, "Save & Quit (alone)"):
		t.check(m.title.visible and FileAccess.get_file_as_string(path) == before, "Save & Quit left the last good save alone")
	Rig.done(m)
