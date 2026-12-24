extends RefCounted
## MP-VIEW lane M (2026-12-09): game/main.gd as the multiplayer view hub. `main.me` (my pid) and _push_me, the
## --mp-players debug colonies, the camera following MY hero, a re-attach (the session's attached(s, false)) keeping
## the view, the local pending mirror (pause / speed in multiplayer), my toasts only, and a guest never "Autosaved".
## Scene tests on a real main (the test_build_mode.gd pattern); no session: a tiny fake `net` where one is needed.

const Defs = preload("res://sim/defs.gd")
const Sim = preload("res://sim/sim.gd")
const SaveSystem = preload("res://sim/save_system.gd")
const Settings = preload("res://ui/settings.gd")
const MeView = preload("res://game/me_view.gd")

const SCENE_SEED := 4242
const DT := 1.0 / 60.0

func _new_main(t):
	var m = load("res://game/main.gd").new()
	m.show_title = false
	var dir := _tmp(t) + "mpview_main/"
	m.save_dir = dir + "saves/"
	m.worlds_dir = dir + "worlds/"
	t.root.add_child(m)
	m.quick_path = m.save_dir + "quick.json"
	return m

static func _tmp(t) -> String:
	var d = t.get("tmp_dir")
	return String(d) if d != null else "user://test_tmp/%d/" % OS.get_process_id()

static func _mp_sim(n: int, sd := SCENE_SEED):
	var s = Sim.new()
	s.new_game(sd)
	load("res://game/main.gd").add_debug_players(s, n)
	return s

static func _key(k: Key, pressed := true) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = pressed
	return e

func _tap(m, k: Key) -> void:
	m._input(_key(k))
	m._unhandled_input(_key(k))
	m._input(_key(k, false))

## A stand-in for net/session.gd: only what main reads outside _process (role, my_pid, close()).
static func _fake_net(role: String, pid: int):
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar role := \"\"\nvar my_pid := -1\nvar alpha := 1.0\nvar ls = null\nfunc close() -> void:\n\tpass\n"
	gs.reload()
	var n = Node.new()
	n.set_script(gs)
	n.role = role
	n.my_pid = pid
	return n

static func _probe():
	var gs := GDScript.new()
	gs.source_code = "extends Node\nvar me := 0\n"
	gs.reload()
	var n = Node.new()
	n.set_script(gs)
	return n

# --- --mp-players (static: no scene) ---------------------------------------------------------------------------------

func test_mp_view_debug_players_near_and_deterministic(t) -> void:
	var a = _mp_sim(4)
	var b = _mp_sim(4)
	t.check(a.players.size() == 4, "--mp-players=4 -> 4 colonies: %d" % a.players.size())
	var h0: Vector2i = a.players[0].colony.home
	for k in range(1, a.players.size()):
		var hk: Vector2i = a.players[k].colony.home
		t.check(hk == b.players[k].colony.home, "player %d placed the same way twice: %s / %s" % [k, hk, b.players[k].colony.home])
		var dx: int = absi(Defs.wrap_delta_sub(hk.x * Defs.SUB, h0.x * Defs.SUB)) / Defs.SUB
		# (an offset of <= MP_DEBUG_SPACING tiles each way, then find_landing's widest ring, LANDING_SEARCH_STAGES' last: 400)
		var near: int = int(load("res://game/main.gd").MP_DEBUG_SPACING) + 416
		t.check(maxi(dx, absi(hk.y - h0.y)) <= near, "player %d lands near player 0: %s vs %s" % [k, hk, h0])
		t.check(hk != h0, "player %d has its own home" % k)
		for j in k:                  # mp-bench: lands never overlap, so every debug colony can build in full
			var hj: Vector2i = a.players[j].colony.home
			t.check(Defs.tile_dist(hk, hj) > 2 * Defs.COLONY_RADIUS, "players %d and %d share land: %s vs %s" % [k, j, hk, hj])
	var c = _mp_sim(99)
	t.check(c.players.size() == 6, "--mp-players clamps to Player.MAX (6): %d" % c.players.size())
	var one = _mp_sim(1)
	t.check(one.players.size() == 1, "--mp-players=1 adds nobody: %d" % one.players.size())

# --- me / _push_me ---------------------------------------------------------------------------------------------------

func scene_test_mp_view_me_and_push(t) -> void:
	var m = _new_main(t)
	var s = _mp_sim(3)
	m._attach(s)
	t.check(m.me == 0, "no session, no --me: me = 0 (%d)" % m.me)
	var p = _probe()
	m.add_child(p)
	p.me = 7
	m._push_me()
	t.check(p.me == 0, "_push_me hands me to a node that declares it: %d" % p.me)
	m.me = 2
	t.check(p.me == 2, "changing me pushes it at once: %d" % p.me)
	# A session's pid wins; it is clamped to the world's players.
	var fake = _fake_net("client", 1)
	m.net = fake
	t.check(m._pick_me() == 1, "net.my_pid = 1 -> me 1: %d" % m._pick_me())
	fake.my_pid = 9
	t.check(m._pick_me() == 2, "a pid past the players clamps: %d" % m._pick_me())
	fake.my_pid = -1
	t.check(m._pick_me() == 0, "no pid yet (welcome pending) -> 0: %d" % m._pick_me())
	m.net = null
	fake.free()
	m._attach(s)
	t.check(m.me == 0 and p.me == 0, "a plain attach re-picks me (0) and pushes it: %d / %d" % [m.me, p.me])
	m.queue_free()

# --- camera follows MY hero ------------------------------------------------------------------------------------------

func scene_test_mp_view_camera_follows_my_hero(t) -> void:
	var m = _new_main(t)
	var s = _mp_sim(2)
	m._attach(s)
	m._process(DT)
	var w_sub: int = Defs.WORLD_W * Defs.SUB
	var spp: float = float(Defs.SUB / Defs.TILE_PX)
	var got0: int = posmod(roundi(m.render_px.x * spp), w_sub)
	t.check(absi(Defs.wrap_delta_sub(got0, s.hero_x)) <= Defs.SUB, "me 0: camera on player 0's hero: %d vs %d" % [got0, s.hero_x])
	var hx1: int = MeView.hero_x(s, 1)
	var hy1: int = MeView.hero_y(s, 1)
	t.check(absi(Defs.wrap_delta_sub(hx1, s.hero_x)) + absi(hy1 - s.hero_y) > 4 * Defs.SUB, "the two heroes stand apart (test is meaningful)")
	m.me = 1
	m._reset_view()
	m._process(DT)
	var got1: int = posmod(roundi(m.render_px.x * spp), w_sub)
	t.check(absi(Defs.wrap_delta_sub(got1, hx1)) <= Defs.SUB, "me 1: camera x on MY hero: %d vs %d" % [got1, hx1])
	t.check(absf(m.render_px.y * spp - hy1) <= Defs.SUB, "me 1: camera y on MY hero: %.0f vs %d" % [m.render_px.y * spp, hy1])
	t.check(absf(m.chunks.origin_y - m.render_px.y) <= float(load("res://game/main.gd").ORIGIN_SHIFT_PX) + 1.0, "floating origin near MY hero")
	t.check(m.my_hero_tile() == s.hero_tile_for(1), "my hero tile = player 1's: %s" % m.my_hero_tile())
	t.check(m.my_colony() == s.players[1].colony, "my colony = player 1's")
	m.queue_free()

# --- re-attach keeps the view ----------------------------------------------------------------------------------------

func scene_test_mp_view_reattach_keeps_view(t) -> void:
	var m = _new_main(t)
	var s = _mp_sim(2)
	m._attach(s, true)
	m._process(DT)
	m._ux += Defs.WORLD_W * Defs.SUB          # one lap east of the seam: the unwrapped x must survive
	m._process(DT)
	var ux0: int = m._ux
	var laps0: int = m.laps
	var ox0: float = m.chunks.origin_x
	m._set_zoom(m.zoom * 0.75)
	var z0: float = m.zoom
	m.open_map()
	m.inventory.open(s)
	for bd in s.colony.buildings:
		m.select_building(int(bd.id))
		break
	var map_open: bool = m.map_view.visible
	var inv_open: bool = m.inventory.is_open()
	var bid: int = m.selected_id
	t.check(map_open and inv_open, "set up: the map and the inventory are open (%s / %s)" % [map_open, inv_open])
	if bid == 0:
		print("  (mp_view: no building at the start: selection not exercised)")
	# The session's re-attach: every machine re-loads the same world at the same turn (a new Sim object).
	var s2 = Sim.new()
	var err: String = SaveSystem.from_json(SaveSystem.to_json(s, Settings.VERSION), s2)
	t.check(err == "", "round trip: %s" % err)
	m._net_attached(s2, false)
	m._process(DT)
	t.check(m.sim == s2, "re-attach points the view at the re-loaded sim")
	t.check(laps0 == 1 and m.laps == laps0 and absi(m._ux - ux0) <= Defs.SUB, "camera kept: laps %d -> %d, ux %d -> %d" % [laps0, m.laps, ux0, m._ux])
	t.check(m.chunks.origin_x == ox0, "floating origin kept: %.0f -> %.0f" % [ox0, m.chunks.origin_x])
	t.check(is_equal_approx(m.zoom, z0), "zoom kept")
	t.check(m.map_view.visible, "the map stays open")
	t.check(m.inventory.is_open(), "an open screen stays open")
	if bid != 0:
		t.check(m.selected_id == bid, "selection kept: %d" % m.selected_id)
	# A plain attach (a load / new world) still resets all of it.
	m._attach(s2)
	t.check(m.laps == 0 and not m.map_view.visible and m.selected_id == 0 and not m.inventory.is_open(), "a fresh attach resets the view")
	m.queue_free()

# --- the pending mirror ----------------------------------------------------------------------------------------------

func scene_test_mp_view_pending_mirror(t) -> void:
	var m = _new_main(t)
	var s = Sim.new()
	s.new_game(SCENE_SEED)
	m._attach(s)
	s.speed = 1
	s._queue.clear()
	# Single player: unchanged (stacks on sim._queue; the mirror notes nothing).
	m.change_speed(1)
	m.change_speed(1)
	var q: Array = []
	for c in s._queue:
		if c.get("type") == "speed":
			q.append(int(c.value))
	t.check(q == [2, 3], "single player: rapid + stacks on _queue: %s" % [q])
	t.check(m._pend.is_empty(), "single player notes nothing")
	s._queue.clear()
	# Multiplayer: commands leave through net_out (the session's outbox) and never sit in _queue.
	var sent: Array = []
	s.net_out = func(c): sent.append(c)
	m.change_speed(1)
	m.change_speed(1)
	var sp: Array = []
	for c in sent:
		if c.get("type") == "speed":
			sp.append(int(c.value))
	t.check(sp == [2, 3], "multiplayer: rapid + stacks on my pending speed: %s" % [sp])
	_tap(m, KEY_P)
	_tap(m, KEY_P)
	var ps: Array = []
	for c in sent:
		if c.get("type") == "pause":
			ps.append(bool(c.on))
	t.check(ps == [true, false], "multiplayer: a P double-tap toggles twice: %s" % [ps])
	t.check(s._queue.is_empty(), "nothing went into _queue")
	# Landing: once the agreed value is what I asked for, nothing of it is pending.
	s.speed = 3
	t.check(m._pend_value("speed", 0, 3) == 3, "speed landed")
	var left := 0
	for e in m._pend:
		if e[0] == "speed":
			left += 1
	t.check(left == 0, "landed speed entries go: %d left" % left)
	# Refused / clamped: entries expire.
	for e in m._pend:
		e[3] = Time.get_ticks_msec() - int(load("res://game/main.gd").PEND_MS) - 10
	t.check(m._pend_value("pause", 0, 0) == 0 and m._pend.is_empty(), "stale entries expire: %s" % [m._pend])
	s.net_out = null
	m.queue_free()

# --- my toasts; a guest never "Autosaved" ----------------------------------------------------------------------------

## Nothing on screen and nothing waiting (lane news-said: messages wait their turn).
static func _quiet(m) -> void:
	m.hud.clear_news()
	m.hud._toast_until = 0

func scene_test_mp_view_toasts_mine_and_guest_autosave(t) -> void:
	var m = _new_main(t)
	var s = _mp_sim(2)
	m._attach(s, true)
	s.events.clear()
	s.event_to.clear()
	s.events.append("for zero")
	s.event_to.append(0)
	s.events.append("for one")
	s.event_to.append(1)
	m.me = 0
	_quiet(m)
	m._update_hud()
	t.check(m.hud.news_waiting().is_empty(), "me 0 is not told player 1's: %s" % [m.hud.news_waiting()])
	t.check(m.hud._toast == "for zero", "me 0 sees its own newest toast: '%s'" % m.hud._toast)
	s.events.append("for zero")
	s.event_to.append(0)
	s.events.append("for one")
	s.event_to.append(1)
	m.me = 1
	_quiet(m)
	m._update_hud()
	t.check(m.hud.news_waiting().is_empty(), "me 1 is not told player 0's: %s" % [m.hud.news_waiting()])
	t.check(m.hud._toast == "for one", "me 1 sees its own: '%s'" % m.hud._toast)
	m.hud._toast = "-"
	_quiet(m)
	s.events.append("for zero only")
	s.event_to.append(0)
	m._update_hud()
	t.check(m.hud._toast == "-", "someone else's toast is not shown: '%s'" % m.hud._toast)
	s.events.append("for all")
	s.event_to.append(-1)
	m._update_hud()
	t.check(m.hud._toast == "for all", "everyone's toast is shown: '%s'" % m.hud._toast)
	# A guest: save_world returns "" (it never saves); no "Autosaved".
	var fake = _fake_net("client", 1)
	m.net = fake
	m.hud._toast = "-"
	m.autosave()
	t.check(m.hud._toast == "-", "a guest's autosave toasts nothing: '%s'" % m.hud._toast)
	m.net = null
	fake.free()
	m.queue_free()
