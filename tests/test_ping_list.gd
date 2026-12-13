extends RefCounted
## Online list with ping (lane ping-list): net/ping.gd math (smoothing, bar thresholds, wire table), the session's
## ping round (host table out, pong in, client own row), the Tab / ` players list (ui/tab_list.gd: header, shows / hides,
## single player = hidden + key off, order, late mark, offline = no ping, redraws only on signals) and the Players
## panel's ping cells (online rows only, updated in place).

const Ping = preload("res://net/ping.gd")
const Session = preload("res://net/session.gd")
const EUI = preload("res://ui/econ/econ_ui.gd")
const PingBars = preload("res://ui/ping_bars.gd")
const TabList = preload("res://ui/tab_list.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Hud = preload("res://ui/hud.gd")
const Contract = preload("res://ui/contract.gd")

class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var world := "Maple Hollow"
	var list: Array = []
	func players_info() -> Array:
		return list.duplicate(true)
	func world_title() -> String:
		return world
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return code

static func _p(pid: int, nm: String, on: bool, me := false, host := false, ms := -1, late := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": "Civ %d" % pid, "color": pid, "online": on, "host": host, "me": me,
		"banned": false, "ping": ms if on else -1, "late": late}

## A client's view of six colonies (me = Mia): mixed pings, Leo offline, Ana stalling the world.
static func _six() -> FakeSession:
	var s := FakeSession.new()
	s.role = "client"
	s.my_pid = 1
	s.list = [_p(2, "Leo", false), _p(4, "Kai", true, false, false, 172), _p(0, "Owen", true, false, true),
		_p(3, "Ana", true, false, false, 312, true), _p(1, "Mia", true, true, false, 48),
		_p(5, "alexandrina", true, false, false, 95)]
	return s

static func _key(pressed: bool, echo := false) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = TabList.HOLD_KEY
	e.keycode = TabList.HOLD_KEY
	e.pressed = pressed
	e.echo = echo
	return e

static func _done() -> void:
	Contract.unbind_net()
	PlayersPanel.removed_pids.clear()

# --- Pure --------------------------------------------------------------------------------------------------------

func test_ping_smooth_and_text(t) -> void:
	t.check(Ping.smooth(-1, 80) == 80, "first sample is the value")
	t.check(Ping.smooth(100, 200) == 130, "EMA 0.3: %d" % Ping.smooth(100, 200))
	t.check(Ping.smooth(100, -5) == 100 and Ping.smooth(100, Ping.MAX_SAMPLE_MS + 1) == 100, "bad samples ignored")
	t.check(Ping.text(-1) == "" and Ping.text(123) == "123 ms", "text: '%s'" % Ping.text(123))

func test_ping_bar_thresholds(t) -> void:
	var want := {-1: 0, 0: 3, 99: 3, 100: 2, 249: 2, 250: 1, 5000: 1}
	for ms in want:
		t.check(Ping.bars(ms) == want[ms], "bars(%d) = %d, want %d" % [ms, Ping.bars(ms), want[ms]])
	t.check(PingBars.color_for(50) == EUI.GOOD, "green under 100 ms")
	t.check(PingBars.color_for(150) == PingBars.YELLOW, "yellow under 250 ms")
	t.check(PingBars.color_for(250) == EUI.BAD, "red at 250 ms")
	t.check(PingBars.color_for(-1) == PingBars.OFF, "no ping = faint")

func test_ping_wire_table(t) -> void:
	var table := {2: 120, 5: 48}
	var back := Ping.parse_table(JSON.parse_string(JSON.stringify(Ping.to_wire(table))))
	t.check(back == table, "table round trip: %s" % str(back))
	t.check(Ping.parse_table({"x": 5, "3": "slow", "4": 7.0}) == {4: 7}, "junk dropped")
	t.check(Ping.parse_table([1, 2]) == {}, "not a table = empty")

## Host: one ping round queues the table (active peers with a measurement), then a ping, to every active peer only;
## a pong updates the smoothed rtt; a client's ping is echoed. Client: its own row is its own measurement.
func test_session_ping_round(t) -> void:
	var s = Session.new()
	s.role = "host"
	s._peers = {1: {"state": "active", "slot": 1, "pid": 2, "rtt": 120, "q": []},
		2: {"state": "active", "slot": 2, "pid": 3, "rtt": -1, "q": []},
		3: {"state": "joining", "slot": -1, "pid": 4, "rtt": 50, "q": []}}
	s._late = [3]
	var emitted := [0]
	s.pings_changed.connect(func(): emitted[0] += 1)
	s._ping_round(1000)
	t.check(emitted[0] == 1, "host round emits pings_changed once")
	t.check(s._ping_at == 1000 + Session.PING_EVERY_MS, "next round in PING_EVERY_MS")
	var q: Array = s._peers[1].q
	t.check(q.size() == 2 and s._peers[2].q.size() == 2 and s._peers[3].q.is_empty(), "active peers only: %s" % str(q))
	var m = JSON.parse_string(String(q[0])) if q.size() == 2 else {}
	var pg = JSON.parse_string(String(q[1])) if q.size() == 2 else {}
	t.check(m is Dictionary and String(m.get("t", "")) == "pings", "table first: %s" % str(m))
	t.check(pg is Dictionary and String(pg.get("t", "")) == "ping" and int(pg.get("ms", 0)) == 1000, "then a ping")
	var table := Ping.parse_table(m.get("p", {})) if m is Dictionary else {}
	t.check(table == {2: 120}, "only measured peers in the table: %s" % str(table))
	t.check(m is Dictionary and Session._int_list(m.get("late", [])) == [3], "late pids ride along")
	t.check(s.ping_of(2) == 120 and s.ping_of(3) == -1 and s.ping_of(0) == -1, "host ping_of")
	t.check(s.late_pids() == [3], "late_pids")
	s._host_msg(1, {"t": "pong", "ms": Time.get_ticks_msec() - 60})
	var rtt := int(s._peers[1].rtt)
	t.check(rtt >= 100 and rtt <= 110, "pong smooths the rtt toward 60: %d" % rtt)
	s._host_msg(2, {"t": "ping", "ms": 777})
	var echo = JSON.parse_string(String(s._peers[2].q[-1]))
	t.check(echo is Dictionary and String(echo.t) == "pong" and int(echo.ms) == 777, "a client's ping is echoed")
	var c = Session.new()                   # a client fills its table from the wire; its own row is its own rtt
	c.role = "client"
	c.my_pid = 3
	c.my_ping = 60
	c._pings = table
	t.check(c.ping_of(2) == 120 and c.ping_of(3) == 60 and c.ping_of(0) == -1 and c.ping_of(5) == -1, "client ping_of")
	s.free()
	c.free()

func test_tab_list_order(t) -> void:
	var names: Array = []
	for p in TabList.order(_six().list):
		names.append(String(p.name))
	t.check(names == ["Owen", "Mia", "alexandrina", "Ana", "Kai", "Leo"], "host, me, by name, then offline: %s" % str(names))

# --- Scene -------------------------------------------------------------------------------------------------------

func scene_test_tab_list_hold(t) -> void:
	_done()
	var hud = Hud.new()
	t.root.add_child(hud)
	hud.set_status("1x")
	var tl = hud.tab_list
	t.check(tl != null and tl.session == null and not tl.visible, "single player: no session, hidden")
	t.check(not tl.is_processing_unhandled_key_input() and not tl.is_processing_input(), "single player: key off")
	tl._unhandled_key_input(_key(true))
	t.check(not tl.shown and not tl.visible, "single player: the key shows nothing")
	var s := _six()
	hud.bind_session(s)
	t.check(tl.session == s and tl.is_processing_unhandled_key_input(), "multiplayer: key on")
	t.check(not tl.shown and tl.builds == 0, "hidden until the key: nothing built")
	t.check(not s.pings_changed.is_connected(tl.rebuild), "hidden: not connected")
	hud.get_viewport().push_input(_key(true))
	t.check(tl.shown and tl.visible, "holding ` shows the list")
	t.check(tl.is_processing_input(), "shown: watches for the release")
	t.check(tl.title_label.text == "Maple Hollow" and tl.count_label.text == "5/6 online",
		"header: %s | %s" % [tl.title_label.text, tl.count_label.text])
	t.check(tl.ping_label.text == "your ping 48 ms" and tl.ping_label.get_theme_color(&"font_color") == EUI.GOOD,
		"client header: %s" % tl.ping_label.text)
	var order: Array = []
	for r in tl.list_box.get_children():
		order.append(String(r.name))
	t.check(order == ["Row_0", "Row_1", "Row_5", "Row_3", "Row_4", "Row_2"], "row order: %s" % str(order))
	var host_row: Node = tl.rows[0]
	t.check(host_row.get_node("Ping/Ms").text == "Host" and not host_row.get_node("Ping/Bars").visible, "host row: Host")
	t.check(tl.rows[1].get_node("Name").text == "Mia (you)" and tl.rows[1].get_node("Ping/Ms").text == "48 ms",
		"my row: %s" % tl.rows[1].get_node("Ping/Ms").text)
	t.check(tl.rows[3].get_node("Ping/Bars").ms == 312 and tl.rows[3].get_node("Late").text == "waiting", "Ana: late, 312")
	t.check(tl.rows[4].get_node("Late").text == "", "Kai: not late")
	t.check(not tl.rows[2].has_node("Ping") and tl.rows[2].modulate.a < 0.6, "offline: dimmed, no ping")
	var b0: int = tl.builds
	for i in 20:
		hud.set_status("1x")
	t.check(tl.builds == b0, "never per frame")
	s.list[3].late = false
	s.list[3].ping = 140
	s.pings_changed.emit()
	t.check(tl.builds == b0 + 1 and tl.rows[3].get_node("Ping/Ms").text == "140 ms", "pings_changed redraws once")
	t.check(not tl.rows[3].has_node("Late"), "nobody late: no waiting column")
	s.roster_changed.emit()
	t.check(tl.builds == b0 + 2, "roster_changed redraws")
	hud.get_viewport().push_input(_key(true, true))
	t.check(tl.shown and tl.builds == b0 + 2, "key repeat: no change")
	hud.get_viewport().push_input(_key(false))
	t.check(not tl.shown and not tl.visible and not tl.is_processing_input(), "release hides")
	s.pings_changed.emit()
	t.check(tl.builds == b0 + 2 and not s.pings_changed.is_connected(tl.rebuild), "hidden: signals dropped")
	var field := LineEdit.new()                  # typing (console, chat): never shown
	hud.root.add_child(field)
	field.grab_focus()
	tl._unhandled_key_input(_key(true))
	t.check(not tl.shown, "a focused text field keeps the list hidden")
	field.release_focus()
	field.queue_free()
	tl._unhandled_key_input(_key(true))
	t.check(tl.shown, "shown again")
	tl.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	t.check(not tl.shown, "window focus lost hides")
	tl._unhandled_key_input(_key(true))
	hud.bind_session(null)
	hud.set_status("1x")
	t.check(not tl.shown and tl.session == null and not tl.is_processing_unhandled_key_input(), "back to single player: off")
	hud.queue_free()
	_done()

## A playing host has no round trip. On a server the same colony is a client, even on the server's PC.
func scene_test_tab_list_host_and_admin(t) -> void:
	var tl := TabList.new()
	t.root.add_child(tl)
	var host := FakeSession.new()
	host.list = [_p(0, "Owen", true, true, true)]
	tl.follow(host)
	tl.tab_down()
	t.check(tl.ping_label.text == "you are the host" and tl.rows[0].get_node("Ping/Ms").text == "Host",
		"host header: %s" % tl.ping_label.text)
	var s = Session.new()
	s.role = "client"
	s._srv = true
	s._admin = true
	s.my_pid = 0
	s.ls.sim = load("res://sim/sim.gd").new()
	s.ls.roster = {1: {"pid": 0}}
	tl.follow(s)
	tl.tab_down()
	t.check(tl.ping_label.text == "your ping ..." and tl.rows[0].get_node("Ping/Ms").text == "...",
		"server admin before the first ping: %s" % tl.ping_label.text)
	for ms in [0, 63, 100, 250]:
		s.my_ping = ms
		s.pings_changed.emit()
		t.check(tl.ping_label.text == "your ping %d ms" % ms and tl.ping_label.get_theme_color(&"font_color") == PingBars.color_for(ms),
			"server admin header: %s" % tl.ping_label.text)
		t.check(tl.rows[0].get_node("Ping/Ms").text == "%d ms" % ms and tl.rows[0].get_node("Ping/Bars").visible,
			"server admin row: %s" % tl.rows[0].get_node("Ping/Ms").text)
	tl.hide_list()
	s.free()
	tl.queue_free()

func scene_test_panel_ping_cells(t) -> void:
	_done()
	var s := FakeSession.new()
	s.list = [_p(0, "Owen", true, true, true), _p(1, "Mia", true, false, false, 48), _p(2, "Leo", false)]
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.rows[1].has_node("Ping") and p.rows[1].get_node("Ping/Ms").text == "48 ms", "online row: bars + ms")
	t.check(not p.rows[0].has_node("Ping") and p.rows[0].get_node("HostMark").text == "Host", "host row: Host in the ping column, no ms")
	t.check(not p.rows[2].has_node("Ping"), "offline row: no ping")
	var b0: int = p.builds
	var kick = p.buttons.get("kick_1")
	s.list[1].ping = 260
	s.pings_changed.emit()
	t.check(p.builds == b0 and p.ping_updates == 1, "a ping table updates in place, no rebuild")
	t.check(p.rows[1].get_node("Ping/Ms").text == "260 ms" and p.rows[1].get_node("Ping/Bars").ms == 260, "row updated")
	t.check(kick != null and p.buttons.get("kick_1") == kick, "buttons kept")
	p.close()
	s.pings_changed.emit()
	t.check(p.ping_updates == 1, "closed: nothing")
	p.queue_free()
	_done()
