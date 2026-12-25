extends RefCounted
## Lane mp-view-c: the view's "mine" reads in a shared world (game/me_view.gd). Each test builds one world, checks the
## single-player (N=1) path first, then lands a second player on the same sim (sim.add_player) and checks that the
## view reads MY player's things (me = 1), not player 0's compat fields:
## qol_wp (death waypoint flag sent once per attach / Options change, read from MY explore), sleep (refused in a
## shared world), discord_presence (friends line), alerts (_col / _tr / _over), command_mode (my_orders /
## my_colony / _my_crew) and selection_layer (ids / selectable). Light stand-ins only: no main scene.

const Defs = preload("res://sim/defs.gd")
const Skies = preload("res://tests/sky.gd")
const Sim = preload("res://sim/sim.gd")
const Orders = preload("res://sim/orders.gd")
const ViewApi = preload("res://sim/citizens/view_api.gd")
const MeView = preload("res://game/me_view.gd")
const QolWp = preload("res://game/qol_wp.gd")
const Sleep = preload("res://game/sleep.gd")
const Presence = preload("res://game/discord/discord_presence.gd")
const Alerts = preload("res://game/alerts.gd")
const CommandMode = preload("res://game/command_mode.gd")
const SelectionLayer = preload("res://game/selection_layer.gd")

const SEED := 515151

class FakeSettings extends RefCounted:
	var death_waypoint := false

class FakeHud extends RefCounted:
	var toasts: Array = []
	var coords := ""
	func toast(msg: String) -> void:
		toasts.append(msg)
	func set_coords(s: String) -> void:
		coords = s

## A stand-in main for the RefCounted / Node helpers that only read main.sim, main.settings, main.me, main.hud.
class FakeMain extends RefCounted:
	var sim = null
	var settings = null
	var me := 0
	var hud = null
	var hud_survival = null

## discord_presence.desired() takes a Node with `playing`.
class NodeMain extends Node:
	var playing := true
	var settings = null
	var sim = null
	var me := 0

func _sim():
	var s = Sim.new()
	s.new_game(SEED)
	return s

## Lands "Sam" (pid 1) on s. pick_landing first, else ~400 tiles east of player 0's home (as test_mp_core does).
static func _add_sam(t, s) -> bool:
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		var at: Vector2i = s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y)
		p = s.add_player("Sam", "Free Folk", 1, at)
	t.check(p != null and s.players.size() == 2, "setup: add_player failed (players %d)" % s.players.size())
	t.check(s.acting == 0, "setup: acting %d after add_player" % s.acting)
	return p != null and s.players.size() == 2 and MeView.is_mp(s)

static func _ko_cmds(s) -> Array:
	var out: Array = []
	for c in s._queue:
		if c.get("type") == "waypoint" and c.get("op") == "ko_auto":
			out.append(c)
	return out

## An agent of col that Orders.can_order accepts (with citizens on, the works crew: makes one if none is).
static func _orderable(col) -> Dictionary:
	for a in col.agents:
		if Orders.can_order(a, col):
			return a
	for a in col.agents:
		if col.get("cit") != null and Orders.can_work(a, col):
			a["gov"] = 1
			if Orders.can_order(a, col):
				return a
	return {}

# --- qol_wp: the death-waypoint flag ------------------------------------------------------------------

func test_mpviewc_qolwp_ko_auto_once_and_mine(t) -> void:
	var s = _sim()
	var hud := FakeHud.new()
	var m := FakeMain.new()
	m.sim = s
	m.settings = FakeSettings.new()          # Options: death waypoint OFF
	m.hud_survival = hud
	var mine = s.players[0].colony
	if mine.tech.unlocked(QolWp.SURVEY):
		t.check(false, "setup: Surveying unlocked on a new game (update() would need the coordinates UI)")
		return
	# N=1 control: the per-frame compare path sends once for one difference, as before.
	t.check(s.explore.ko_auto, "setup: ko_auto off on a new game")
	var q = QolWp.new()
	var n0: int = _ko_cmds(s).size()
	for i in 20:
		q.update(m)
	t.check(_ko_cmds(s).size() - n0 == 1, "N=1: %d ko_auto commands for one change (want 1)" % (_ko_cmds(s).size() - n0))
	s._queue.clear()

	if not _add_sam(t, s):
		return
	if s.players[1].colony.tech.unlocked(QolWp.SURVEY):
		t.check(false, "setup: Surveying unlocked for player 1")
		return
	# Player 0's flag already matches the option (off); MY flag (pid 1) is on. Reading player 0's sends nothing.
	s.players[0].explore.ko_auto = false
	s.players[1].explore.ko_auto = true
	m.me = 1
	q = QolWp.new()                          # a fresh attach
	var p0: int = s.pending_count()
	for i in 30:
		q.update(m)
	var c := _ko_cmds(s)
	t.check(s.pending_count() - p0 == 1, "MP attach: %d commands queued over 30 frames (want exactly 1)" % (s.pending_count() - p0))
	t.check(c.size() == 1 and not bool(c[0].on), "MP attach: not one ko_auto off from MY explore: %s" % [c])
	# The flag lands (stand-in for the step that carries it): no re-send.
	s.players[1].explore.ko_auto = false
	for i in 30:
		q.update(m)
	t.check(s.pending_count() - p0 == 1, "MP: re-sent after the flag landed (%d queued)" % (s.pending_count() - p0))
	# The Options toggle changes: once, never per frame, even while the flag is in flight.
	m.settings.death_waypoint = true
	for i in 30:
		q.update(m)
	c = _ko_cmds(s)
	t.check(s.pending_count() - p0 == 2, "MP Options change: %d queued in total (want 2)" % (s.pending_count() - p0))
	t.check(c.size() == 2 and bool(c[1].on), "MP Options change: last ko_auto not on: %s" % [c])
	# Another player's flag differing never triggers a send (player 0 is still off, the option is on).
	t.check(not s.players[0].explore.ko_auto, "setup: player 0's flag moved")
	for i in 10:
		q.update(m)
	t.check(s.pending_count() - p0 == 2, "MP: a compare against player 0's flag sent (%d queued)" % (s.pending_count() - p0))
	# me = 0 in the same world: reads player 0's explore (off) against the option (on) on a fresh attach.
	s._queue.clear()
	m.me = 0
	var q0 = QolWp.new()
	for i in 10:
		q0.update(m)
	c = _ko_cmds(s)
	t.check(c.size() == 1 and bool(c[0].on), "MP me=0: not one ko_auto on for player 0's flag: %s" % [c])
	t.check(QolWp.my_pid(m) == 0, "my_pid(me=0) = %d" % QolWp.my_pid(m))
	m.me = 1
	t.check(QolWp.my_pid(m) == 1, "my_pid(me=1) = %d" % QolWp.my_pid(m))
	t.check(QolWp.my_pid(FakeSettings.new()) == 0, "my_pid without a `me` field is not 0")

# --- sleep: refused in a shared world -----------------------------------------------------------------

func test_mpviewc_sleep_refused_in_shared_world(t) -> void:
	Skies.both(func(_live): _mpviewc_sleep_refused_in_shared_world(t))

func _mpviewc_sleep_refused_in_shared_world(t) -> void:
	var s = _sim()
	var hud := FakeHud.new()
	var m := FakeMain.new()
	m.sim = s
	m.hud = hud
	var sl = Sleep.new()
	sl.main = m
	Skies.clock(s, Defs.NIGHT_START)
	t.check(s.is_night(), "setup: not night at NIGHT_START")
	# N=1 control: no MP refusal toast (single player sleeps on its own rules).
	if not Sleep.can_sleep(s):
		t.check(not sl.request(), "N=1: request() true while can_sleep() is false")
		t.check(not hud.toasts.has(Sleep.MP_BLOCKED), "N=1: the shared-world toast showed in single player")
	if not _add_sam(t, s):
		sl.free()
		return
	t.check(not Sleep.can_sleep(s), "can_sleep() true in a 2-player world")
	t.check(not sl.request(), "request() true in a 2-player world")
	t.check(not sl.sleeping, "sleeping set in a 2-player world")
	t.check(hud.toasts.has(Sleep.MP_BLOCKED), "Z at night in a shared world did not say why: %s" % [hud.toasts])
	# By day: still refused, no toast.
	hud.toasts.clear()
	Skies.clock(s, 0)
	t.check(not sl.request() and hud.toasts.is_empty(), "by day: request() or a toast in a 2-player world")
	sl.free()

# --- discord_presence: the friends line ---------------------------------------------------------------

func test_mpviewc_discord_friends(t) -> void:
	t.check(Presence.friends_text(1) == "Playing with 1 friend", "friends_text(1): %s" % Presence.friends_text(1))
	t.check(Presence.friends_text(2) == "Playing with 2 friends", "friends_text(2): %s" % Presence.friends_text(2))
	t.check(Presence.friends_text(0) == "Playing with 0 friends", "friends_text(0): %s" % Presence.friends_text(0))
	var s = _sim()
	var p = Presence.new()
	var fm := NodeMain.new()
	fm.sim = s
	# N=1 control: no friends line, player 0's colony as before.
	t.check(Presence.friends_present(s, 0) == 0, "N=1: friends_present %d" % Presence.friends_present(s, 0))
	var d1: Dictionary = p.desired(fm)
	t.check(not d1.has("state"), "N=1: a friends line in single player: %s" % [d1])
	t.check(d1.details == Presence.details_text(true, int(s.day), int(s.colony.population())), "N=1 details: %s" % d1.details)
	if not _add_sam(t, s):
		fm.free()
		p.free()
		return
	fm.me = 1
	t.check(Presence.friends_present(s, 0) == 1 and Presence.friends_present(s, 1) == 1, "2 present: friends %d / %d (want 1 / 1)" % [Presence.friends_present(s, 0), Presence.friends_present(s, 1)])
	var d2: Dictionary = p.desired(fm)
	t.check(String(d2.get("state", "")) == "Playing with 1 friend", "MP state line: %s" % [d2])
	var pop1 := int(s.players[1].colony.population())
	t.check(d2.details == Presence.details_text(true, int(s.day), pop1), "MP details not MY colony's: %s (pop %d)" % [d2.details, pop1])
	# An offline player is not company; I never count myself.
	s.players[1].present = false
	t.check(Presence.friends_present(s, 0) == 0, "offline player 1 counted: %d" % Presence.friends_present(s, 0))
	t.check(Presence.friends_present(s, 1) == 1, "player 0 not counted for me=1: %d" % Presence.friends_present(s, 1))
	s.players[1].present = true
	fm.free()
	p.free()

# --- alerts: MY colony ----------------------------------------------------------------------------------

func test_mpviewc_alerts_my_colony(t) -> void:
	var s = _sim()
	var al = Alerts.new()
	t.check(al._col(s) == s.colony, "N=1: _col is not sim.colony")
	t.check(al._tr(s) == s.trade, "N=1: _tr is not sim.trade")
	t.check(not al._over(s), "N=1: _over on a new game")
	if not _add_sam(t, s):
		al.free()
		return
	al.me = 1
	t.check(al._col(s) == s.players[1].colony, "me=1: _col is not players[1].colony")
	t.check(al._col(s) != s.colony, "me=1: _col is player 0's sim.colony")
	t.check(al._tr(s) == s.players[1].trade, "me=1: _tr is not players[1].trade")
	s.players[1].defeated = true
	t.check(al._over(s), "me=1: MY defeat not seen")
	t.check(not bool(s.game_over), "setup: game_over moved")
	al.me = 0
	t.check(al._col(s) == s.players[0].colony, "me=0: _col is not players[0].colony")
	t.check(not al._over(s), "me=0: player 1's defeat read as mine")
	s.players[1].defeated = false
	al.free()

# --- command_mode: MY orders / colony / crew ----------------------------------------------------------

func test_mpviewc_command_mode_mine(t) -> void:
	var s = _sim()
	var cm = CommandMode.new()
	var fm := FakeMain.new()
	cm.main = fm
	t.check(cm.my_orders() == null and cm.my_colony() == null, "no sim: not null")
	fm.sim = s
	t.check(cm.my_orders() == s.orders, "N=1: my_orders is not sim.orders")
	t.check(cm.my_colony() == s.colony, "N=1: my_colony is not sim.colony")
	if not _add_sam(t, s):
		cm.free()
		return
	cm.me = 1
	t.check(cm.my_orders() == s.players[1].orders, "me=1: my_orders is not players[1].orders")
	t.check(cm.my_orders() != s.orders, "me=1: my_orders is player 0's sim.orders")
	t.check(cm.my_colony() == s.players[1].colony, "me=1: my_colony is not players[1].colony")
	var cz = s.players[1].colony.get("cit")
	var want_crew: int = cz.crew_ids().size() if cz != null else -1
	t.check(cm._my_crew() == want_crew, "me=1: _my_crew %d (want %d)" % [cm._my_crew(), want_crew])
	cm.me = 0
	t.check(cm.my_orders() == s.players[0].orders and cm.my_colony() == s.players[0].colony, "me=0: not player 0's")
	cm.main = null
	t.check(cm.my_orders() == null and cm.my_colony() == null, "no main: not null")
	cm.free()

# --- selection_layer: only MY colony's agents --------------------------------------------------------

func test_mpviewc_selection_mine_only(t) -> void:
	var s = _sim()
	var sl = SelectionLayer.new()
	sl.sim = s
	var a0: Dictionary = _orderable(s.colony)
	if a0.is_empty():
		t.check(false, "setup: no orderable colonist in player 0's colony")
		sl.free()
		return
	# N=1 control.
	var sel := {}
	sel[a0.id] = true
	sl.selected = sel
	t.check(sl.ids() == [int(a0.id)], "N=1: ids %s (want [%d])" % [sl.ids(), int(a0.id)])
	if not _add_sam(t, s):
		sl.free()
		return
	var a1: Dictionary = _orderable(s.players[1].colony)
	if a1.is_empty():
		t.check(false, "setup: no orderable colonist in player 1's colony")
		sl.free()
		return
	t.check(int(a0.id) != int(a1.id), "setup: agent ids not world-unique (%d)" % int(a0.id))
	var both := {}
	both[a0.id] = true
	both[a1.id] = true
	sl.selected = both
	sl.me = 1
	t.check(sl.ids() == [int(a1.id)], "me=1: ids %s (want only mine, [%d])" % [sl.ids(), int(a1.id)])
	sl.me = 0
	t.check(sl.ids() == [int(a0.id)], "me=0: ids %s (want only mine, [%d])" % [sl.ids(), int(a0.id)])
	if ViewApi.on(s):
		sl.me = 1
		t.check(sl.selectable(int(a1.id)), "me=1: my crew member not selectable")
		t.check(not sl.selectable(int(a0.id)), "me=1: player 0's crew member selectable")
		sl.me = 0
		t.check(sl.selectable(int(a0.id)) and not sl.selectable(int(a1.id)), "me=0: selectable not mine only")
	sl.free()
