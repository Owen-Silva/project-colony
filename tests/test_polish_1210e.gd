extends RefCounted
## Lane polish-1210e: the Players panel's rows share one ping column and one status column. The host's own row shows
## "Host" where the other rows show a ping, and its "Online" sits under the others' (it used to sit far right, past the
## guests' button column). Offline and banned rows keep the same columns. A ban ask still moves nothing.

const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Contract = preload("res://ui/contract.gd")

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(2560, 1440)]

## A host session with Kick / Move to new PC / Link another PC / Ban on every guest row (as the MP shots).
class FakeHost extends RefCounted:
	signal roster_changed
	signal pings_changed
	var role := "host"
	var code := "CZMY-ADFV"
	var my_pid := 0
	var list: Array = []
	var calls: Array = []
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(pid: int) -> String:
		calls.append(["kick", pid])
		return ""
	func ban(pid: int) -> String:
		calls.append(["ban", pid])
		return ""
	func rotate_code() -> String:
		return code
	func new_claim(pid: int) -> String:
		calls.append(["claim", pid])
		return ""
	func claim_info(_pid: int) -> Dictionary:
		return {}
	func cancel_claim(_pid: int) -> String:
		return ""
	func new_link(pid: int) -> String:
		calls.append(["link", pid])
		return ""
	func link_info(_pid: int) -> Dictionary:
		return {}
	func cancel_link(_pid: int) -> String:
		return ""

# --- helpers (as tests/test_polish_1210c.gd) ---------------------------------------------------------------------

static func _sort(n: Node) -> void:
	if n is Container and (n as Control).is_visible_in_tree():
		n.notification(Container.NOTIFICATION_SORT_CHILDREN)
	for c in n.get_children():
		_sort(c)

static func _layout(n: Node) -> void:
	for i in 3:
		_sort(n)
		for l: Label in n.find_children("*", "Label", true, false):
			l.get_minimum_size()
			l.update_minimum_size()
		_resize(n)
	_sort(n)

static func _resize(n: Node) -> void:
	if n is Control and not (n.get_parent() is Container):
		var c := n as Control
		var b := c.offset_bottom
		c.offset_bottom = b + 1.0
		c.offset_bottom = b
	for ch in n.get_children():
		_resize(ch)

static func _viewport(t, vp: Vector2i) -> SubViewport:
	var sv := SubViewport.new()
	sv.size = vp
	t.root.add_child(sv)
	return sv

static func _scale(n: Node) -> void:
	for sc in n.find_children("ThemeScaler", "", true, false):
		sc._check()

static func _done(sv: SubViewport, keep: int) -> void:
	sv.get_parent().remove_child(sv)
	sv.free()
	GameTheme.ui_scale = keep

static func _p(pid: int, name: String, ping: int, host := false, me := false, online := true, banned := false) -> Dictionary:
	return {"pid": pid, "name": name, "civ": "House " + name, "color": pid, "online": online, "host": host, "me": me,
		"ping": ping, "banned": banned}

## The row's ping-column node: "HostMark" (host), "Ping" (online guest) or "PingSlot" (offline / banned).
static func _ping_node(p, pid: int) -> Control:
	var h: Node = p.rows[pid]
	for n in ["HostMark", "Ping", "PingSlot"]:
		if h.has_node(n):
			return h.get_node(n) as Control
	return null

static func _rect(p, pid: int, path: String) -> Rect2:
	return ((p.rows[pid] as Node).get_node(path) as Control).get_global_rect()

## Every row: the ping column ends at the same x, and "Online" / "Offline" / "Banned" starts and ends at the same x
## (within 1 px). Returns [ping end, status start, status end] of the first row.
static func _check_columns(t, p, pids: Array, what: String) -> Array:
	var pe0 := -1.0
	var ss0 := -1.0
	var se0 := -1.0
	for pid: int in pids:
		var pn := _ping_node(p, pid)
		t.check(pn != null, "%s: row %d has a ping column" % [what, pid])
		if pn == null:
			continue
		var pe := pn.get_global_rect().end.x
		var st := _rect(p, pid, "Status")
		if pe0 < 0.0:
			pe0 = pe
			ss0 = st.position.x
			se0 = st.end.x
			continue
		t.check(absf(pe - pe0) <= 1.0, "%s: row %d ping column ends at %.1f, row %d at %.1f" % [what, pid, pe, pids[0], pe0])
		t.check(absf(st.position.x - ss0) <= 1.0 and absf(st.end.x - se0) <= 1.0,
			"%s: row %d status at %.1f..%.1f, row %d at %.1f..%.1f" % [what, pid, st.position.x, st.end.x, pids[0], ss0, se0])
	return [pe0, ss0, se0]

# --- 1: the host's row lines up with the others ------------------------------------------------------------------

func scene_test_polish_1210e_players_host_row_in_columns(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in SIZES:
		var sv := _viewport(t, vp)
		var s := FakeHost.new()
		s.list = [_p(0, "Hosty", -1, true, true), _p(1, "Alice", 523), _p(2, "Bob", 87), _p(3, "Cara", -1, false, false, false),
			_p(4, "Dan", -1, false, false, false, true)]
		var p = PlayersPanel.new()
		sv.add_child(p)
		_scale(p)
		p.open(s)
		_layout(p.root)
		var k := float(GameTheme.ui_scale)
		var pids := [0, 1, 2, 3, 4]
		var hm: Label = (p.rows[0] as Node).get_node("HostMark")
		t.check(hm.text == "Host" and not (p.rows[0] as Node).has_node("Ping"), "%s: the host row shows Host in the ping column" % vp)
		t.check((p.rows[1] as Node).get_node("Ping/Ms").text == "523 ms", "%s: Alice's ping shown" % vp)
		# "Host" ends where the guests' "523 ms" ends
		t.check(absf(hm.get_global_rect().end.x - _rect(p, 1, "Ping/Ms").end.x) <= 1.0,
			"%s: Host ends at %.1f, Alice's ms at %.1f" % [vp, hm.get_global_rect().end.x, _rect(p, 1, "Ping/Ms").end.x])
		var c0 := _check_columns(t, p, pids, "%s host view" % vp)
		for pid: int in pids:
			var civ: Control = (p.rows[pid] as Node).get_node("Civ")
			t.check(civ.size.x >= PlayersPanel.ROW_CIV_ART * k - 0.5, "%s: row %d house name keeps %.0f px" % [vp, pid, civ.size.x])
			t.check(_rect(p, pid, "Actions").end.x <= p.panel.get_global_rect().end.x + 0.5, "%s: row %d buttons inside the panel" % [vp, pid])
		# a ban ask on Bob's row moves no column on any row (the host's included)
		p.buttons["ban_2"].pressed.emit()
		_layout(p.root)
		t.check(p.buttons["ban_2"].text == "Ban for good?", "%s: Bob asks" % vp)
		var c1 := _check_columns(t, p, pids, "%s during the ask" % vp)
		t.check(absf(c1[0] - c0[0]) <= 1.0 and absf(c1[1] - c0[1]) <= 1.0, "%s: the ask moved the columns %s -> %s" % [vp, c0, c1])
		p.buttons["ban_3"].pressed.emit()          # Cara (offline: no Kick) asks; Bob goes back to plain Ban
		_layout(p.root)
		var c2 := _check_columns(t, p, pids, "%s after the ask" % vp)
		t.check(absf(c2[0] - c0[0]) <= 1.0 and absf(c2[1] - c0[1]) <= 1.0, "%s: columns back %s -> %s" % [vp, c0, c2])
		# a ping table updates in place and keeps the columns
		s.list[2]["ping"] = 999
		s.pings_changed.emit()
		_layout(p.root)
		t.check((p.rows[2] as Node).get_node("Ping/Ms").text == "999 ms", "%s: Bob's ping updated in place" % vp)
		_check_columns(t, p, pids, "%s after a ping table" % vp)
		t.check(s.calls.is_empty(), "%s: asking never bans: %s" % [vp, s.calls])
		p.close()
		Contract.unbind_net()
		Contract.me_override = -1
		PlayersPanel.removed_pids.clear()
		_done(sv, keep)

## A guest's panel (no buttons): the host's row still lines up with the others.
func scene_test_polish_1210e_players_guest_view_columns(t) -> void:
	var keep: int = GameTheme.ui_scale
	for vp: Vector2i in [Vector2i(1280, 720), Vector2i(2560, 1440)]:
		var sv := _viewport(t, vp)
		var s := FakeHost.new()
		s.role = "client"
		s.my_pid = 1
		s.list = [_p(0, "Hosty", -1, true), _p(1, "Alice", 48, false, true), _p(2, "Bob", 312), _p(3, "Cara", -1, false, false, false)]
		var p = PlayersPanel.new()
		sv.add_child(p)
		_scale(p)
		p.open(s)
		_layout(p.root)
		t.check(not (p.rows[1] as Node).has_node("Actions") and not p.host_box.visible, "%s: a guest sees no buttons" % vp)
		_check_columns(t, p, [0, 1, 2, 3], "%s guest view" % vp)
		p.close()
		Contract.unbind_net()
		Contract.me_override = -1
		PlayersPanel.removed_pids.clear()
		_done(sv, keep)
