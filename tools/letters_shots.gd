extends SceneTree
## Letters UI screenshots (lane letters-ui), each at 1280x720, 1366x768 and 2560x1440 ("<name>_<height>.png"):
##   write      the write dialog to Mia with a gift of logs (To, text + counter, gift + amount, travel estimate)
##   finding    Send pressed: "A colonist is walking your letter to Mia's colony: about N min." while the road search runs, Send greyed out
##              (a stand-in Job that never finishes, so the state holds for the shot; nothing is sent)
##   inbox      the mailbox Inbox: two new letters (one with a gift) above two read ones
##   sent       the mailbox Sent tab: on the way, delivered (gift kept in part), lost on the road
##   giftonly   the Inbox with a gift sent on its own (no text): "A gift from Leo" + "+ 12 food", marked New
##   toast      a letter arriving: the toast and the Letters button's badge beside the players chip
##   syslines   bottom-left system lines (names tinted in the player's colour), on layer 8 over the goal cards (7);
##              the goal panel (layer 9) is closed first so nothing covers them
##   panel      the Players panel with "Letter" and "Deals" on the other players' rows
## A real game underneath (--no-title); the letters UI follows a fake host (fake sim with three colonies, a real
## sim/letters.gd) and a fake session bound to the HUD, so nothing reaches the real sim.
## Letters in the fake sim are hand-made with every field (nothing goes through the real sim, so no routes needed).
## Every saved shot logs one line "LETTERS SHOT <name> <size> <path>".
## Usage: <godot> --path . --resolution 1280x720 -s tools/letters_shots.gd -- --no-title --out=DIR
## Cloud: tools/cloud_letters_shots.sh

const Letters = preload("res://sim/letters.gd")
const Defs = preload("res://sim/defs.gd")
const LettersUI = preload("res://ui/letters/letters_ui.gd")
const LettersView = preload("res://ui/letters/letters_view.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")

class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	signal sys_line(line: Dictionary)
	var role := "host"
	var world := "Maple Hollow"
	var code := "MAPLE-4821"
	var my_pid := 0
	var list: Array = []
	var sys_lines: Array = []
	func world_title() -> String:
		return world
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return code

class FakeColony extends RefCounted:
	var stock: Array = []
	var stock_reserved: Array = []
	var agents: Array = []
	var home := Vector2i.ZERO
	var cit = null
	func _init(h: Vector2i, people: int) -> void:
		home = h
		stock.resize(Defs.RES_NAMES.size())
		stock.fill(0)
		stock_reserved.resize(Defs.RES_NAMES.size())
		stock_reserved.fill(0)
		for i in people:
			agents.append({"b": 0})      # idle

class FakePlayer extends RefCounted:
	var name := ""
	var color := 0
	var defeated := false
	var colony = null

class FakeSim extends RefCounted:
	var tick := 30 * 60 * 25
	var players: Array = []
	var letters = null
	func player(pid: int):
		return players[pid] if pid >= 0 and pid < players.size() else null

## A road search that never ends: holds the "Finding a road..." state for the shot.
class StuckJob extends RefCounted:
	var done := false
	var keys := PackedInt32Array()
	func step(_budget_usec: int) -> bool:
		return false

class FakeHost extends Node:
	var sim = null
	var me := 0
	var hud = null
	var selection_layer = null
	var sent: Array = []
	func _enq(c: Dictionary) -> void:
		sent.append(c)

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]

var main
var out := "shots_letters"
var _q: Array = []
var _t := 0.0
var _sess: FakeSession
var _host: FakeHost
var _ui
var _lt
var _next_id := 1

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): print("LETTERS window %s" % root.get_window().size)])
	for i in SIZES.size():
		var sz: Vector2i = SIZES[i]
		var tag := str(sz.y)
		if i > 0:
			_q.append([0.2, func(): root.get_window().size = sz])
			_q.append([1.0, func(): print("LETTERS window %s (asked %s)" % [root.get_window().size, sz])])
		_steps(tag)
	_q.append([0.3, func(): print("LETTERS DONE")])

func _process(d: float) -> bool:
	_t += d
	if _q.is_empty():
		return true
	if _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	var p := "%s/%s.png" % [out, name]
	var err: int = img.save_png(p)
	if err != OK:
		print("LETTERS SHOT FAILED %s error %d" % [p, err])
		return
	print("LETTERS SHOT %s %s %s" % [name, img.get_size(), p])

func _steps(tag: String) -> void:
	_q.append([0.1, func(): _setup()])
	_q.append([0.8, func(): _open_write()])
	_q.append([0.6, func(): _shot("write_%s" % tag)])
	_q.append([0.1, func(): _finding()])
	_q.append([0.6, func(): _shot("finding_%s" % tag)])
	_q.append([0.1, func(): _to_inbox()])
	_q.append([0.6, func(): _shot("inbox_%s" % tag)])
	_q.append([0.1, func(): _ui.mailbox.show_tab("sent")])
	_q.append([0.6, func(): _shot("sent_%s" % tag)])
	_q.append([0.1, func(): _gift_only()])
	_q.append([0.6, func(): _shot("giftonly_%s" % tag)])
	_q.append([0.1, func(): _arrive()])
	_q.append([0.6, func(): _shot("toast_%s" % tag)])
	_q.append([0.1, func(): _sys_lines()])
	_q.append([0.6, func(): _shot("syslines_%s" % tag)])
	_q.append([0.0, func(): _sys_check(tag)])
	_q.append([0.1, func(): _open_panel()])
	_q.append([0.6, func(): _shot("panel_%s" % tag)])
	_q.append([0.1, func(): _teardown()])

static func _p(pid: int, nm: String, civ: String, on: bool, me := false, host := false, ms := -1) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": civ, "color": pid, "online": on, "host": host, "me": me, "banned": false,
		"ping": ms if on else -1, "late": false}

func _fake_sim() -> FakeSim:
	var s := FakeSim.new()
	var names := ["Owen", "Mia", "Leo", "Ana"]
	var homes := [Vector2i(120, 80), Vector2i(260, 140), Vector2i(60, 300), Vector2i(400, 90)]
	for i in names.size():
		var p := FakePlayer.new()
		p.name = names[i]
		p.color = i
		p.colony = FakeColony.new(homes[i], 9)
		s.players.append(p)
	var c = s.players[0].colony
	c.stock[Defs.res_index("logs")] = 46
	c.stock[Defs.res_index("stone")] = 18
	c.stock[Defs.res_index("food")] = 64
	c.stock[Defs.res_index("wheat")] = 9
	c.stock[Defs.res_index("bread")] = 7
	return s

func _add(from: int, to: int, text: String, ago_s: int, state := "delivered", read := false, res := "", n := 0, got := -1) -> void:
	var sent: int = int(_host.sim.tick) - ago_s * 30
	_lt.letters.append({"id": _next_id, "from": from, "to": to, "text": text,
		"res": Defs.res_index(res) if res != "" else -1, "n": n, "got": got, "sent": sent, "state": state,
		"at": sent + 1500 if state != "road" else -1, "read": read})
	_next_id += 1
	_lt.version += 1

func _setup() -> void:
	if main.has_method("set_hand"):
		main.set_hand("")
	if main.sim != null and "events" in main.sim:
		main.sim.events.clear()
	_sess = FakeSession.new()
	_sess.list = [_p(0, "Owen", "Riverfolk", true, true, true), _p(1, "Mia", "Stonehold", true, false, false, 48),
		_p(2, "Leo", "Ashen Clans", true, false, false, 95), _p(3, "Ana", "Tidewater", false)]
	main.hud.bind_session(_sess)
	_host = FakeHost.new()
	_host.sim = _fake_sim()
	_host.hud = main.hud
	_host.selection_layer = main.get("selection_layer")
	root.add_child(_host)
	_lt = Letters.new()
	_host.sim.letters = _lt
	_next_id = 1
	# oldest first: the sim appends letters as they are sent (its inbox orders by that)
	_add(3, 0, "Hello neighbour! We are camped by the river south of you.", 1500, "delivered", true)
	_add(2, 0, "Thanks for the stone. The wall is up on the east side now.", 900, "delivered", true)
	_add(2, 0, "Wolves on the ridge again last night. Keep your herd close until it snows.", 160)
	_add(1, 0, "Our wheat failed this autumn. Sending some bread to trade later, if you can spare logs.", 70,
		"delivered", false, "bread", 6, 6)
	_add(0, 3, "Welcome! Come by the stone bridge when you are settled.", 1200, "lost", false, "food", 10, -1)
	_add(0, 2, "Wall stone as promised.", 600, "delivered", false, "stone", 20, 12)
	_add(0, 1, "Logs are on the way. Tell me when the mill is up.", 40, "road", false, "logs", 15)
	_ui = LettersUI.new()
	root.add_child(_ui)
	_ui.attach(_host, _sess)
	_ui.sys_lines.keep_clear = func(): return LettersUI.hud_rects_of(main)   # lane letters-int: the real HUD's rects

func _open_write() -> void:
	_ui.open_write(1)
	var wd = _ui.write_dialog
	wd.body.text = "Mia, the wolves came down the ridge last night. Logs for your wall are coming with this " \
		+ "courier. Keep the north gate shut until the snow melts."
	wd._on_text()
	wd.pick_gift("logs")
	wd.set_amount(15)
	wd.body.release_focus()

func _finding() -> void:
	var wd = _ui.write_dialog
	wd.job_fn = func(_w, _a: Vector2i, _b: Vector2i): return StuckJob.new()
	wd.send()

func _gift_only() -> void:
	_ui.desk.close()
	_add(2, 0, "", 20, "delivered", false, "food", 12, 12)
	_ui._check()
	_mailbox()
	_ui.mailbox.inbox_btn.pressed.emit()      # the desk opens on the tab last used (Sent)

func _to_inbox() -> void:
	_ui.write_dialog.close()
	_mailbox()

## civs-b2: the mailbox is the desk's Letters tab.
func _mailbox() -> void:
	_ui.open_deals(-1)
	_ui.desk.tab_letters.pressed.emit()

func _arrive() -> void:
	_ui.desk.close()
	_add(2, 0, "Can you spare iron? We found ore but have no smith yet.", 1)
	_ui._check()

func _sys_lines() -> void:
	var gc: Node = main.get_node_or_null("GoalCards")
	if gc != null and String(gc.get("shown")) == "panel" and gc.has_method("_show"):
		gc.call("_show", "wait")      # the "Choose a goal" panel (layer 9) would sit over the lines
	var now := Time.get_ticks_msec()
	for ln in [{"text": "Mia joined the world", "pid": 1, "color": 1, "ms": now},
			{"text": "Ana left", "pid": 3, "color": 3, "ms": now},
			{"text": "Leo's courier reached Owen", "pid": 2, "color": 2, "ms": now}]:
		_sess.sys_line.emit(ln)

## lane letters-int: the lines' box against every real HUD panel rect (letters_ui.gd hud_rects_of(main)).
## Prints "LETTERS SYSLINES <tag> box=<rect> rects=<n> overlaps=<k>" (k must be 0) and each overlap.
func _sys_check(tag: String) -> void:
	var b: Rect2 = _ui.sys_lines.placed
	var rects: Array = LettersUI.hud_rects_of(main)
	var hits := 0
	for r: Rect2 in rects:
		if b.intersects(r):
			hits += 1
			print("LETTERS SYSLINES OVERLAP %s box=%s rect=%s" % [tag, b, r])
	var gc: Node = main.get_node_or_null("GoalCards")
	print("LETTERS SYSLINES %s box=%s rects=%d overlaps=%d goal=%s %s" % [tag, b, rects.size(), hits,
		gc.get("shown") if gc != null else "-", gc.get("placed") if gc != null else "-"])

func _open_panel() -> void:
	if main.hud.has_method("open_players"):
		main.hud.open_players()

func _teardown() -> void:
	for p in get_nodes_in_group(PlayersPanel.GROUP):
		if p.has_method("close"):
			p.close()
	_ui.detach()
	_ui.queue_free()
	_host.queue_free()
	main.hud.bind_session(null)
