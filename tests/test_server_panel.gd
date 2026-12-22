extends RefCounted
## Server mode, app side (lane sm-app-panel): the Players panel's admin controls gate on session.is_admin() (a
## server's colony-0 client gets them, a non-admin client and the server's own process get none, a normal host as
## before), Link another PC (code + expiry + Cancel), a colony's linked PCs with Remove -> unlink(pid, id), Stop
## server (asks once more), admin_note lines, rebuilds only on roster_changed / admin_note; and the helper snapshot
## of a colony-0 client of a server (server mode, admin, colony 0 as its own). Fixed test keys only.

const Contract = preload("res://ui/contract.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const WorldSnapshot = preload("res://ui/helper/world_snapshot.gd")
const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")

const LINK_AT := 1765238400            # a fixed "linked" time (unix seconds)

## Today's host API only (no is_admin / server_mode / links): a normal host must look as before.
class PlainHost extends RefCounted:
	signal roster_changed
	signal pings_changed
	var role := "host"
	var code := "ABCD-1234"
	var my_pid := 0
	var list: Array = []
	var calls: Array = []
	var claims := {}
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(pid: int) -> String:
		calls.append(["kick", pid])
		return ""
	var ban_code := ""                  # the new invite code a ban makes ("" = this session keeps the old one)
	func ban(pid: int) -> String:
		calls.append(["ban", pid])
		if ban_code != "" and role == "host":
			code = ban_code             # on an admin's PC it comes with admin_info, just before the admin_note
		return ""
	func rotate_code() -> String:
		calls.append(["rotate"])
		return code
	func new_claim(pid: int) -> String:
		calls.append(["claim", pid])
		if pid == 0:
			return "The host's colony is played on the host's PC."
		claims[pid] = "CLAM-%04d" % pid
		roster_changed.emit()
		return ""
	func claim_info(pid: int) -> Dictionary:
		return {"code": claims[pid], "expires": 0} if claims.has(pid) else {}
	func cancel_claim(pid: int) -> String:
		calls.append(["cancel_claim", pid])
		claims.erase(pid)
		roster_changed.emit()
		return ""

## The server-mode admin API (net/session.gd, lane sm-net), recording every call. `admin` / `server` are what
## is_admin() / server_mode() say; role "client" = the admin plays from another PC (answers come as admin_note).
class AdminSession extends PlainHost:
	signal admin_note(op: String, why: String)
	var admin := true
	var server := true
	var links := {}                     # pid -> {code, expires}
	var pcs := {}                       # pid -> [{id, added, linked, online}]
	var link_refusal := ""
	func is_admin() -> bool:
		return admin
	func server_mode() -> bool:
		return server
	func new_link(pid: int) -> String:
		calls.append(["new_link", pid])
		if link_refusal != "":
			return link_refusal
		links[pid] = {"code": "LINK-%04d" % pid, "expires": int(Time.get_unix_time_from_system()) + 24 * 3600 - 60}
		roster_changed.emit()
		return ""
	func link_info(pid: int) -> Dictionary:
		return links.get(pid, {})
	func cancel_link(pid: int) -> String:
		calls.append(["cancel_link", pid])
		links.erase(pid)
		roster_changed.emit()
		return ""
	func linked_pcs(pid: int) -> Array:
		return pcs.get(pid, []).duplicate(true)
	func unlink(pid: int, id: String) -> String:
		calls.append(["unlink", pid, id])
		var keep: Array = []
		for pc in pcs.get(pid, []):
			if String(pc.id) != id:
				keep.append(pc)
		pcs[pid] = keep
		roster_changed.emit()
		return ""
	func stop_server() -> String:
		calls.append(["stop"])
		return ""

static func _p(pid: int, nm: String, on: bool, me := false, host := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": "Civ%d" % pid, "color": pid, "online": on, "host": host, "me": me,
		"banned": false, "ping": -1, "late": false}

## A server's admin client: me = colony 0 (no Host mark: the server plays no colony), Mia online, Leo offline.
static func _admin() -> AdminSession:
	var s := AdminSession.new()
	s.role = "client"
	s.my_pid = 0
	s.list = [_p(0, "Owen", true, true), _p(1, "Mia", true), _p(2, "Leo", false)]
	return s

static func _admin_keys(p) -> Array:
	var out: Array = []
	for k in p.buttons.keys():
		var ks := String(k)
		for pre in ["kick_", "ban_", "move_", "link_", "unlink_", "claim_"]:
			if ks.begins_with(pre):
				out.append(ks)
	return out

static func _done() -> void:
	Contract.unbind_net()
	Contract.me_override = -1
	PlayersPanel.removed_pids.clear()

# --- Players panel ---------------------------------------------------------------------------------------------------

func scene_test_server_panel_admin_gate(t) -> void:
	var s := _admin()
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.is_admin() and p.server_mode(), "admin client of a server")
	t.check(p.host_box.visible and p.code_label.text == "ABCD-1234", "admin sees the invite code: %s" % p.code_label.text)
	for k in ["kick_1", "ban_1", "move_1", "link_1", "ban_2", "move_2", "link_2"]:
		t.check(p.buttons.has(k), "admin has %s: %s" % [k, p.buttons.keys()])
	t.check(not p.buttons.has("kick_2"), "offline player: no Kick")
	t.check(p.buttons.has("link_0"), "a server's admin can link another PC to their own colony 0")
	t.check(not p.buttons.has("kick_0") and not p.buttons.has("ban_0") and not p.buttons.has("move_0"),
		"no Kick / Ban / Move on colony 0")
	t.check(p.stop_button.visible and p.stop_button.text == "Stop server", "Stop server shown to a server's admin")
	p.close()
	# A non-admin client of the same server: nothing.
	s.admin = false
	s.my_pid = 1
	s.list[0].me = false
	s.list[1].me = true
	p.open(s)
	t.check(not p.host_box.visible and not p.stop_button.visible, "non-admin client: no invite code, no Stop server")
	t.check(_admin_keys(p).is_empty(), "non-admin client: no admin buttons: %s" % [_admin_keys(p)])
	t.check(p.kick_player(2) != "" and p.link_pc(2) != "" and p.stop_server() != "" and s.calls.is_empty(),
		"non-admin actions never reach the session: %s" % [s.calls])
	p.close()
	# The server's own process (host, server, not admin): nothing either.
	s.role = "host"
	s.my_pid = -1
	s.list[1].me = false
	p.open(s)
	t.check(not p.host_box.visible and _admin_keys(p).is_empty(), "the server's own panel shows no admin controls")
	p.queue_free()
	_done()

func scene_test_server_panel_link_code(t) -> void:
	var s := _admin()
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(not p.link_box.visible, "no Link codes box before a link")
	p.buttons["link_1"].pressed.emit()
	t.check(s.calls == [["new_link", 1]], "Link another PC calls new_link: %s" % [s.calls])
	t.check(p.link_box.visible and p.link_box.has_node("Link_1"), "a Link row for Mia")
	if p.link_box.has_node("Link_1"):
		t.check(String(p.link_box.get_node("Link_1/LinkCode").text) == "LINK-0001", "the row shows the link code")
		t.check(String(p.link_box.get_node("Link_1/LinkExpires").text) == "24 h left",
			"expiry: %s" % p.link_box.get_node("Link_1/LinkExpires").text)
	t.check(p.msg_label.text.begins_with("Making a link code for Mia"), "asking: %s" % p.msg_label.text)
	s.admin_note.emit("new_link", "")
	t.check(p.msg_label.visible and p.msg_label.text.contains("LINK-0001"), "admin_note names the code: %s" % p.msg_label.text)
	t.check(p.buttons.has("link_copy_1") and p.buttons.has("link_cancel_1"), "Copy and Cancel for the link code")
	p.buttons["link_cancel_1"].pressed.emit()
	t.check(s.calls[-1] == ["cancel_link", 1] and not p.link_box.visible, "Cancel calls cancel_link: %s" % [s.calls])
	# The server's own colony 0 code shows too; a refusal is said, not hidden.
	p.buttons["link_0"].pressed.emit()
	t.check(p.link_box.has_node("Link_0"), "link code for colony 0 on a server")
	s.link_refusal = "That colony has not joined yet."
	t.check(p.link_pc(2) == "That colony has not joined yet." and p.msg_label.text == s.link_refusal, "refusal said")
	t.check(PlayersPanel.expires_text(0, 100) == "" and PlayersPanel.expires_text(100, 200) == "expired"
		and PlayersPanel.expires_text(1300, 100) == "20 min left", "expires_text")
	p.queue_free()
	_done()

func scene_test_server_panel_linked_pcs(t) -> void:
	var s := _admin()
	s.pcs[1] = [{"id": "aaaa1111", "added": 0, "linked": false, "online": true},
		{"id": "bbbb2222", "added": LINK_AT, "linked": true, "online": false}]
	s.pcs[2] = [{"id": "cccc3333", "added": 0, "linked": false, "online": false}]
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.list_box.has_node("PCs_1"), "Mia's PCs listed under her row")
	t.check(not p.list_box.has_node("PCs_2"), "a one-PC colony lists nothing (looks as before)")
	if p.list_box.has_node("PCs_1"):
		var own: Label = p.list_box.get_node("PCs_1/PC_aaaa1111/PCLabel")
		var lk: Label = p.list_box.get_node("PCs_1/PC_bbbb2222/PCLabel")
		t.check(own.text == "PC aaaa1111  first PC", "own PC: %s" % own.text)
		t.check(lk.text == "PC bbbb2222  linked " + PlayersPanel.date_text(LINK_AT), "linked PC: %s" % lk.text)
		t.check(p.list_box.has_node("PCs_1/PC_aaaa1111/Dot"), "online dot")
	t.check(p.buttons.has("unlink_1_bbbb2222") and not p.buttons.has("unlink_1_aaaa1111"), "Remove on linked PCs only")
	var b0: int = p.builds
	for i in 20:
		p.notification(Node.NOTIFICATION_PROCESS)
	t.check(p.builds == b0, "no per-frame rebuilds")
	p.buttons["unlink_1_bbbb2222"].pressed.emit()
	t.check(s.calls == [["unlink", 1, "bbbb2222"]], "Remove calls unlink(pid, id): %s" % [s.calls])
	t.check(p.builds == b0 + 2 and not p.list_box.has_node("PCs_1"), "roster_changed rebuilt; the list goes away")
	s.admin_note.emit("unlink", "")
	t.check(p.builds == b0 + 3 and p.msg_label.text == "That PC can no longer play Mia's colony.",
		"admin_note rebuilds once and says it: %s" % p.msg_label.text)
	t.check(PlayersPanel.short_id("0123456789abcdef") == "01234567", "short id = first 8")
	p.queue_free()
	_done()

func scene_test_server_panel_stop_and_notes(t) -> void:
	var s := _admin()
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	p.buttons["stop"].pressed.emit()
	t.check(s.calls.is_empty() and p.stop_button.text == "Stop for everyone?", "first Stop press only asks")
	p.buttons["stop"].pressed.emit()
	t.check(s.calls == [["stop"]] and p.stop_button.text == "Stop server", "second press stops: %s" % [s.calls])
	t.check(p.msg_label.text.begins_with("Stopping the server"), "stop message: %s" % p.msg_label.text)
	s.admin_note.emit("stop", "")
	t.check(p.msg_label.text == "The server is stopping. It saves the world first.", "stop note: %s" % p.msg_label.text)
	# A kick the server refused: the HUD's "removed" mark is taken back and the reason shown.
	var kept: Array = []
	p.kept.connect(func(pid): kept.append(pid))
	p.kick_player(1)
	t.check(PlayersPanel.removed_pids.has(1), "kick asked")
	s.admin_note.emit("kick", "Only the host can do that.")
	t.check(not PlayersPanel.removed_pids.has(1) and kept == [1], "refused kick kept: %s" % [kept])
	t.check(p.msg_label.visible and p.msg_label.text == "Only the host can do that.", "refusal line: %s" % p.msg_label.text)
	s.admin_note.emit("ban", "")
	t.check(p.msg_label.text == "That player is banned from this world. Their colony stays.", "done line: %s" % p.msg_label.text)
	# rotate_code on an admin client: "" now, the code comes with the note.
	s.code = ""
	var c: String = p.new_code()
	t.check(c == "" and p.msg_label.text.begins_with("Asking the server"), "remote new code asks: %s" % p.msg_label.text)
	s.code = "WXYZ-9876"
	s.admin_note.emit("rotate_code", "")
	t.check(p.code_label.text == "WXYZ-9876" and p.msg_label.text.contains("WXYZ-9876"), "new code shown: %s" % p.msg_label.text)
	p.queue_free()
	_done()

## Lane ui-words: a ban that changed the invite code says so and gives the new one. The real Ban button, pressed twice.
func scene_test_server_panel_ban_says_the_new_code(t) -> void:
	const NEW := " The invite code changed too. Friends who have not joined yet need the new one: "
	var s := PlainHost.new()
	s.list = [_p(0, "Owen", true, true, true), _p(1, "Mia", true), _p(2, "Leo", true), _p(3, "Zoe", true)]
	s.ban_code = "NEWC-5678"
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	p.buttons["ban_1"].pressed.emit()
	t.check(s.calls.is_empty() and s.code == "ABCD-1234", "the first press only asks")
	p.buttons["ban_1"].pressed.emit()
	t.check(s.calls == [["ban", 1]], "the second press bans: %s" % [s.calls])
	t.check(p.msg_label.text == "Mia is banned from this world. Their colony stays." + NEW + s.code + ".",
		"the note gives the new code: %s" % p.msg_label.text)
	t.check(p.code_label.text == "NEWC-5678", "the code row shows it too: %s" % p.code_label.text)
	s.ban_code = ""                      # the next ban leaves the code alone: nothing about it
	p.buttons["ban_2"].pressed.emit()
	p.buttons["ban_2"].pressed.emit()
	t.check(p.msg_label.text == "Leo is banned from this world. Their colony stays.", "same code: %s" % p.msg_label.text)
	p.queue_free()
	# An admin on another PC: the server's new code lands with admin_info, then the note.
	var a := _admin()
	p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(a)
	p.buttons["ban_1"].pressed.emit()
	p.buttons["ban_1"].pressed.emit()
	t.check(not p.msg_label.text.contains("invite code"), "before the answer: %s" % p.msg_label.text)
	a.code = "SRVR-2468"
	a.roster_changed.emit()
	a.admin_note.emit("ban", "")
	t.check(p.msg_label.text == "Mia is banned from this world. Their colony stays." + NEW + "SRVR-2468.",
		"the admin's note gives it: %s" % p.msg_label.text)
	p.queue_free()
	_done()

func scene_test_server_panel_normal_host(t) -> void:
	# Today's session (no admin API): as before.
	var s := PlainHost.new()
	s.list = [_p(0, "Owen", true, true, true), _p(1, "Mia", true), _p(2, "Leo", false)]
	var p = PlayersPanel.new()
	t.root.add_child(p)
	p.open(s)
	t.check(p.is_admin() and not p.server_mode(), "a plain host is admin, not a server")
	t.check(p.host_box.visible and p.buttons.has("kick_1") and p.buttons.has("ban_2") and p.buttons.has("move_1"),
		"host controls as before")
	t.check(not p.stop_button.visible and not p.link_box.visible, "no Stop server, no link codes")
	for k in p.buttons.keys():
		t.check(not String(k).begins_with("link_") and not String(k).begins_with("unlink_"), "no link UI: %s" % k)
	p.close()
	p.queue_free()
	# A normal host on the new session (admin, not a server): guests get Link, colony 0 never.
	var a := AdminSession.new()
	a.role = "host"
	a.server = false
	a.list = [_p(0, "Owen", true, true, true), _p(1, "Mia", true)]
	a.pcs[0] = [{"id": "dddd4444", "added": 0, "linked": false, "online": true},
		{"id": "eeee5555", "added": LINK_AT, "linked": true, "online": false}]
	var q = PlayersPanel.new()
	t.root.add_child(q)
	q.open(a)
	t.check(q.buttons.has("link_1") and not q.buttons.has("link_0"), "normal host: Link on guests only")
	t.check(not q.list_box.has_node("PCs_0"), "normal host: no PC list for the host's colony")
	t.check(not q.stop_button.visible, "normal host: no Stop server")
	q.queue_free()
	_done()

# --- Helper snapshot -------------------------------------------------------------------------------------------------

## A stand-in for game/main.gd with what WorldSnapshot.context reads.
class FakeMain:
	extends Node
	var sim
	var me := 0
	var net = null
	var selected_id := 0

func test_server_snapshot_admin_client(t) -> void:
	var s = Sim.new()
	s.new_game(4242)
	var p = s.add_player("Sam", "Free Folk", 1)
	if p == null:
		var h: Vector2i = s.players[0].colony.home
		p = s.add_player("Sam", "Free Folk", 1, s.find_landing(posmod(h.x + 400, Defs.WORLD_W), h.y))
	t.check(p != null, "no second player")
	if p == null:
		return
	s.players[0].name = "Alice"
	var iron := Defs.RES_IDS.find("iron")
	s.colony.stock[iron] = 13579
	p.colony.stock[iron] = 98765
	var net := _admin()
	Contract.bind_net(net)
	var fm := FakeMain.new()
	fm.sim = s
	fm.me = 1                              # main's me is stale: MY pid comes from the bound session (colony 0)
	fm.net = net
	var text := WorldSnapshot.new().build(fm)
	t.check(text.contains("Mode: multiplayer client of a server, admin"), "server + admin mode: %s" % text.substr(0, 300))
	t.check(text.contains("I am \"Alice\""), "colony 0 is mine: %s" % text.substr(0, 400))
	t.check(text.contains("13579") and not text.contains("98765"), "my colony 0's stock, not Sam's")
	net.admin = false
	var t2 := WorldSnapshot.new().build(fm)
	t.check(t2.contains("Mode: multiplayer client of a server, 2 players.") and not t2.contains(", admin"), "non-admin: %s" % t2.substr(0, 200))
	net.role = "host"
	t.check(WorldSnapshot.net_mode(net).begins_with("multiplayer server"), "the server itself")
	t.check(WorldSnapshot.net_mode({"role": "client"}) == "multiplayer client", "a Dictionary net as before")
	fm.free()
	_done()
