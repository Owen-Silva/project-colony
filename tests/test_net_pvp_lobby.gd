extends RefCounted
## Lobby setting "pvp" (relations H10, MP_CONTRACT "Lobby settings"): host only, default on, kept in mp.json, and it
## reaches the sim only as the WORLD command {"type": "pvp", "on": bool} the host grants. The sim side of "pvp" is
## another lane's: these tests check the setting and the commands the host queues (ls._sys), not the sim effect.

const Sim = preload("res://sim/sim.gd")
const Session = preload("res://net/session.gd")
const WorldMp = preload("res://net/world_mp.gd")
const NetPorts = preload("res://tests/net_ports.gd")

const HOST_KEY := "host-key-0123456789abcdef"

## A host on a port the OS picks (tests/net_ports.gd). The old fixed per-PID ports (50000-50999) sit in Linux's
## ephemeral range, and one full suite run failed "could not listen on port 50204 (Already in use)".
func _host(t, mp: String):
	var s = Sim.new()
	s.new_game(515)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = mp
	var err: String = NetPorts.start_host(h, s, "Owen")
	t.check(err == "", "host listens on %d: %s" % [NetPorts.port_of(h) if err == "" else -1, err])
	if err != "":
		h.free()
		return null
	h.ls.pace = false
	return h

func _close(h) -> void:
	if h != null and is_instance_valid(h):
		h.close()
		h.free()

## The pvp commands the host has queued for its next bundle.
static func _pvp_cmds(h) -> Array:
	var out: Array = []
	for c in h.ls._sys:
		if typeof(c) == TYPE_DICTIONARY and String(c.get("type", "")) == "pvp":
			out.append(c)
	return out

func test_net_pvp_lobby_default_on(t) -> void:
	var wm = WorldMp.new()
	t.check(wm.setting("pvp") == true, "a fresh record has pvp on: %s" % [wm.setting("pvp")])
	wm.open("")
	t.check(wm.setting("pvp") == true, "an in-memory world has pvp on")
	var s = Session.new()
	t.check(s.pvp() == true, "a session before hosting reads pvp on")
	s.free()
	var h = _host(t, t.tmp_dir + "pvp_default/mp.json")
	if h == null:
		return
	t.check(h.pvp() == true, "a new hosted world has pvp on")
	t.check(_pvp_cmds(h).is_empty(), "pvp on (the sim default): no command at start: %s" % [h.ls._sys])
	_close(h)

func test_net_pvp_lobby_set_grants_once(t) -> void:
	var h = _host(t, t.tmp_dir + "pvp_set/mp.json")
	if h == null:
		return
	t.check(h.set_pvp(true) == "", "host may set pvp")
	t.check(_pvp_cmds(h).is_empty(), "the unchanged value (on) grants nothing: %s" % [_pvp_cmds(h)])
	t.check(h.set_pvp(false) == "", "host switches pvp off")
	var cmds := _pvp_cmds(h)
	t.check(cmds.size() == 1, "exactly one pvp command: %s" % [cmds])
	if cmds.size() == 1:
		t.check(cmds[0].has("on") and typeof(cmds[0].on) == TYPE_BOOL and cmds[0].on == false,
			"the command carries on: false (bool): %s" % [cmds[0]])
		t.check(cmds[0].keys().size() == 2, "only type and on (tick and by come from the lockstep): %s" % [cmds[0]])
	t.check(h.pvp() == false, "the setting reads off")
	t.check(h.set_pvp(false) == "", "the same value again is not an error")
	t.check(_pvp_cmds(h).size() == 1, "the same value grants nothing more: %s" % [_pvp_cmds(h)])
	t.check(h.set_pvp(true) == "", "back on")
	cmds = _pvp_cmds(h)
	t.check(cmds.size() == 2 and cmds[1].on == true, "a second change grants on: true: %s" % [cmds])
	_close(h)

func test_net_pvp_lobby_non_host_refused(t) -> void:
	var s = Session.new()
	t.check(s.set_pvp(false) != "", "no session: refused")
	t.check(s.pvp() == true and _pvp_cmds(s).is_empty(), "nothing changed, nothing queued")
	s.role = "client"
	t.check(s.set_pvp(false) != "", "a client: refused")
	t.check(s.pvp() == true and _pvp_cmds(s).is_empty(), "client: nothing changed, nothing queued")
	s.free()

func test_net_pvp_lobby_persists_and_reopens_off(t) -> void:
	var mp: String = t.tmp_dir + "pvp_keep/mp.json"
	var h = _host(t, mp)
	if h == null:
		return
	h.set_pvp(false)
	_close(h)
	var wm = WorldMp.new()
	wm.open(mp)
	t.check(wm.setting("pvp") == false, "mp.json keeps pvp off: %s" % [FileAccess.get_file_as_string(mp)])
	# Opening the world again with pvp off: the host tells the sim exactly once.
	h = _host(t, mp)
	if h == null:
		return
	t.check(h.pvp() == false, "the reopened world reads pvp off")
	var cmds := _pvp_cmds(h)
	t.check(cmds.size() == 1 and cmds[0].on == false, "one pvp on:false at world open: %s" % [cmds])
	h.set_pvp(false)
	t.check(_pvp_cmds(h).size() == 1, "re-setting off after open grants nothing more")
	_close(h)

func test_net_pvp_lobby_old_record_loads_on(t) -> void:
	var dir: String = t.tmp_dir + "pvp_old/"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var mp := dir + "mp.json"
	var f := FileAccess.open(mp, FileAccess.WRITE)
	f.store_string(JSON.stringify({"code": "ABCD-EFGH", "players": {}, "banned": [], "created": 1}))
	f.close()
	var wm = WorldMp.new()
	t.check(wm.open(mp) == false, "the old record opens (not created now)")
	t.check(wm.code == "ABCD-EFGH", "its code is kept")
	t.check(wm.setting("pvp") == true, "no settings key = pvp on")
	# A broken settings value falls back to the default too; unknown keys are ignored.
	f = FileAccess.open(mp, FileAccess.WRITE)
	f.store_string(JSON.stringify({"code": "ABCD-EFGH", "settings": {"pvp": "no", "zzz": 1}}))
	f.close()
	wm = WorldMp.new()
	wm.open(mp)
	t.check(wm.setting("pvp") == true and not wm.settings.has("zzz"), "bad value / unknown key ignored: %s" % [wm.settings])
	t.check(wm.set_setting("zzz", 1) == false and wm.set_setting("pvp", 0) == false, "unknown key / wrong type refused")
