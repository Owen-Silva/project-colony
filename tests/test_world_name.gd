extends RefCounted
## Lane v021-names (net/MP_CONTRACT.md "World name in the welcome"): one world, one name. The host's saved meta
## planet_name (a Reroll pick or a typed name) wins everywhere; Names.planet_name(seed) is only the fallback (old saves,
## a host that sent none). Pure tests of the rule (WorldStore.shown_planet), the title's Recent name (_net_world), and a
## real host + client Session over ws://127.0.0.1 (OS-picked port, fixed test keys, mp.json in t.tmp_dir) for the
## welcome's "world" field round trip. The name never enters the sim: host and client hashes stay equal.

const Sim = preload("res://sim/sim.gd")
const Lockstep = preload("res://net/lockstep.gd")
const Session = preload("res://net/session.gd")
const Names = preload("res://sim/names.gd")
const WorldStore = preload("res://game/world_store.gd")
const TitleMenu = preload("res://ui/title_menu.gd")
const NetPorts = preload("res://tests/net_ports.gd")

const SEED := 515
const HOST_KEY := "wname-host-key-0123456789abcdef"
const SAM_KEY := "wname-sam-key-0123456789abcdef"

class Probe extends RefCounted:
	var ended := ""
	var sim = null
	func _init(c) -> void:
		c.ls.pace = false
		c.ended.connect(_on_ended)
		c.attached.connect(_on_attached)
	func _on_ended(w: String) -> void:
		ended = w
	func _on_attached(s, _first: bool) -> void:
		sim = s

class NetDouble extends RefCounted:
	var title := ""
	func world_title() -> String:
		return title

## A rerolled name for SEED that differs from the seed's own (variant 0) name.
static func _reroll() -> String:
	var base := Names.planet_name(SEED)
	for v in range(1, 20):
		var n := Names.planet_name(SEED, v)
		if n != base:
			return n
	return "Kesh Andor"

func test_world_name_rule_meta_wins_seed_is_fallback(t) -> void:
	t.check(WorldStore.shown_planet("Kesh Andor", SEED) == "Kesh Andor", "a meta name wins over the seed's")
	t.check(WorldStore.shown_planet(_reroll(), SEED) == _reroll() and _reroll() != Names.planet_name(SEED),
		"a rerolled name stays the rerolled one: %s vs seed %s" % [_reroll(), Names.planet_name(SEED)])
	t.check(WorldStore.shown_planet("", SEED) == Names.planet_name(SEED), "empty meta name -> the seed's name")
	t.check(WorldStore.shown_planet(null, SEED) == Names.planet_name(SEED), "no meta name (old save) -> the seed's name")
	t.check(WorldStore.shown_planet("   ", SEED) == Names.planet_name(SEED), "blank meta name -> the seed's name")
	t.check(WorldStore.shown_planet("  Tal  Oren ", SEED) == "Tal Oren", "the meta name is cleaned like every stored name")

func test_world_name_store_keeps_the_reroll(t) -> void:
	var store = WorldStore.new(t.tmp_dir + "wname_store/")
	var meta: Dictionary = store.create_world("Rerolled", SEED, 0, _reroll())
	var back: Dictionary = store.world_meta(String(meta.id))
	t.check(String(back.get("planet_name", "")) == _reroll(), "create_world saves the rerolled name: %s" % [back])
	t.check(WorldStore.shown_planet(back.get("planet_name"), int(back.seed)) == _reroll(), "the shown name = the meta name")

func test_world_name_recent_uses_the_session_name(t) -> void:
	var s = Sim.new()
	s.new_game(SEED)
	var n := NetDouble.new()
	n.title = "Kesh Andor"
	t.check(TitleMenu._net_world(n, s) == "Kesh Andor", "Recent saves the session's world name")
	n.title = ""
	t.check(TitleMenu._net_world(n, s) == Names.planet_name(SEED), "no session name -> the seed's name")
	t.check(TitleMenu._net_world(null, s) == Names.planet_name(SEED), "no session -> the seed's name")

func _pump(sessions: Array, done: Callable, ms: int) -> void:
	var t0 := Time.get_ticks_msec()
	while not done.call() and Time.get_ticks_msec() - t0 < ms:
		for x in sessions:
			x.tick(0.0)
		OS.delay_usec(500)

func _close(sessions: Array) -> void:
	for x in sessions:
		if x != null and is_instance_valid(x):
			x.close()
			x.free()

## Host with world_name `wname` (set before start_host, as main.host_world / server_main do), Sam joins; returns
## [host, client] or [] on failure.
func _pair(t, dir: String, wname: String) -> Array:
	var s = Sim.new()
	s.new_game(SEED)
	var h = Session.new()
	h.log_lines = false
	h.key_override = HOST_KEY
	h.mp_path = t.tmp_dir + dir + "/mp.json"
	h.world_name = wname
	var err: String = NetPorts.start_host(h, s, "Owen")
	t.check(err == "", "host listens: %s" % err)
	if err != "":
		h.free()
		return []
	h.ls.pace = false
	var c = Session.new()
	c.log_lines = false
	c.key_override = SAM_KEY
	var pr := Probe.new(c)
	var jerr: String = c.start_join("ws://127.0.0.1:%d" % NetPorts.port_of(h), h.code, "Sam", "")
	if jerr == "":
		_pump([h, c], func(): return pr.sim != null or pr.ended != "", 6000)
	t.check(pr.sim != null and c.my_pid == 1, "Sam joined: pid %d '%s' '%s'" % [c.my_pid, jerr, pr.ended])
	if pr.sim == null:
		_close([c, h])
		return []
	return [h, c]

func test_world_name_welcome_round_trip(t) -> void:
	var wname := _reroll()
	var pair := _pair(t, "wname_rt", wname)
	if pair.is_empty():
		return
	var h = pair[0]
	var c = pair[1]
	t.check(c.world_name == wname, "the welcome carried the host's name: '%s'" % c.world_name)
	t.check(h.world_title() == wname and c.world_title() == wname, "host and guest show one name: '%s' / '%s'" % [h.world_title(), c.world_title()])
	t.check(c.world_title() != Names.planet_name(SEED), "the guest does not rebuild the seed's name")
	_pump([h, c], func(): return c.ls.turn >= h.ls.turn, 3000)
	t.check(Lockstep.state_hash(c.ls.sim) == Lockstep.state_hash(h.ls.sim), "same state hash: the name is not in the sim")
	c.close()
	t.check(c.world_name == "" and h.world_name == wname, "a guest forgets the name on close; the host keeps its own")
	_close([c, h])

func test_world_name_old_host_falls_back_to_seed(t) -> void:
	var pair := _pair(t, "wname_old", "")
	if pair.is_empty():
		return
	var h = pair[0]
	var c = pair[1]
	t.check(c.world_name == "", "no name sent -> none kept: '%s'" % c.world_name)
	t.check(c.world_title() == Names.planet_name(SEED) and h.world_title() == Names.planet_name(SEED),
		"both fall back to the seed's name: '%s' / '%s'" % [h.world_title(), c.world_title()])
	_close([c, h])
