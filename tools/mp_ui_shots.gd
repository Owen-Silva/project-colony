extends SceneTree
## Multiplayer UI screenshots (lane mp-ui-s4), every shot at 1920x1080 and 1280x720 ("<name>_1080/_720.png"):
##   --phase=title (the title screen up):
##     home_<id>             (a) each home design (6 + basic) on a top layer, show_multiplayer = true when the
##                           design has that property (set before add_child, as the title will)
##     title_<page>          (b) the title's "multiplayer" and "names" pages when they exist (preview_recent([...])
##                           first when the title has it); a missing page logs "MP UI SKIP <name> <why>"
##   --phase=game (pass --no-title too: straight into a game):
##     chip                  (d) the HUD players chip on a fake 4-player roster (one offline) plus a join toast
##     panel_host            (c) the Players panel, host view (Kick / Ban / invite code)
##     panel_client          (c) the same roster seen by a client (no host buttons)
## The fake session is bound to the HUD only (hud.bind_session): Contract and the sim stay single player.
## Every saved shot logs "MP UI SHOT <name> <size>".
## Usage: <godot> --path . --resolution 1920x1080 -s tools/mp_ui_shots.gd -- --phase=title --out=DIR
##        <godot> --path . --resolution 1920x1080 -s tools/mp_ui_shots.gd -- --phase=game --no-title --out=DIR
## Cloud: tools/cloud_mp_ui_shots.sh (both phases).

const HomeLoader = preload("res://ui/home/home_loader.gd")
const GameTheme = preload("res://ui/game_theme.gd")
const PlayersPanel = preload("res://ui/players_panel.gd")
const Contract = preload("res://ui/contract.gd")

class FakeSession extends RefCounted:
	signal roster_changed
	var role := "host"
	var code := "MAPLE-4821"
	var my_pid := 0
	var list: Array = []
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return code

const SIZES := [Vector2i(1920, 1080), Vector2i(1280, 720)]

var main
var out := "shots"
var phase := "title"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _holder: CanvasLayer
var _host: FakeSession
var _client: FakeSession

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--phase="):
			phase = a.substr(8)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): print("MP UI phase %s, window %s" % [phase, root.get_window().size])])
	for i in SIZES.size():
		var sz: Vector2i = SIZES[i]
		var tag := "1080" if sz.y == 1080 else "720"
		if i > 0:
			_q.append([0.2, func(): root.get_window().size = sz])
			_q.append([1.0, func(): pass])
		if phase == "title":
			_title_steps(tag)
		else:
			_game_steps(tag)
	_q.append([0.3, func(): print("MP UI DONE %s" % phase)])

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
	img.save_png(p)
	print("MP UI SHOT %s %s" % [name, img.get_size()])

func _skip(name: String, why: String) -> void:
	print("MP UI SKIP %s %s" % [name, why])

static func _has_prop(n: Object, prop: String) -> bool:
	for p in n.get_property_list():
		if String(p.name) == prop:
			return true
	return false

# --- Title phase: (b) the title's multiplayer pages, (a) the home designs ------------------------------------------

func _title_steps(tag: String) -> void:
	for page in ["multiplayer", "names"]:
		_q.append([0.3, func(): _show_title_page(page, tag)])
		_q.append([0.9, func(): _shot_title_page(page, tag)])
	var ids: Array = HomeLoader.list_designs()
	if not ids.has(HomeLoader.FALLBACK_ID):
		ids.append(HomeLoader.FALLBACK_ID)
	for id in ids:
		_q.append([0.2, func(): _show_design(String(id))])
		_q.append([1.2, func(): _shot("home_%s_%s" % [id, tag])])
	_q.append([0.1, func(): _drop_holder()])

func _title():
	return main.title if main != null and "title" in main and main.title != null and is_instance_valid(main.title) else null

func _title_has(page: String) -> bool:
	var t = _title()
	return t != null and "_pages" in t and (t._pages as Dictionary).has(page)

func _show_title_page(page: String, tag: String) -> void:
	var t = _title()
	if t == null:
		_skip("title_%s_%s" % [page, tag], "no title screen (was --no-title passed?)")
		return
	if not _title_has(page):
		_skip("title_%s_%s" % [page, tag], "the title has no '%s' page yet" % page)
		return
	if t.has_method("preview_recent"):
		t.preview_recent([
			{"name": "Maple Hollow", "code": "MAPLE-4821", "host": "Owen", "players": 4, "when": "Tonight"},
			{"name": "Frostline", "code": "FROST-1177", "host": "Mia", "players": 2, "when": "Yesterday"},
			{"name": "Red Dunes", "code": "DUNES-0904", "host": "Leo", "players": 6, "when": "Last week"},
		])
	else:
		_skip("preview_recent_%s" % tag, "the title has no preview_recent()")
	t.show_page(page)

func _shot_title_page(page: String, tag: String) -> void:
	if _title_has(page):
		_shot("title_%s_%s" % [page, tag])

func _show_design(id: String) -> void:
	_drop_holder()
	var d: Node = HomeLoader.load_design(id)
	if d == null:
		_skip("home_%s" % id, "load_design returned null")
		return
	if _has_prop(d, "show_multiplayer"):
		d.set("show_multiplayer", true)
	else:
		_skip("home_%s_mp" % id, "design has no show_multiplayer (shot without it)")
	if _has_prop(d, "planet_name"):
		d.set("planet_name", "Maple Hollow")
	if _has_prop(d, "version_text"):
		d.set("version_text", "v0.1.10")
	_holder = CanvasLayer.new()
	_holder.layer = 100
	root.add_child(_holder)
	if d is Control:
		GameTheme.apply(d)
	_holder.add_child(d)
	if d is Control:
		(d as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _drop_holder() -> void:
	if _holder != null and is_instance_valid(_holder):
		_holder.queue_free()
	_holder = null

# --- Game phase: (d) the HUD chip + a toast, (c) the Players panel host / client views ------------------------------

static func _p(pid: int, nm: String, civ: String, on: bool, me := false, host := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": civ, "color": pid, "online": on, "host": host, "me": me, "banned": false}

func _sessions() -> void:
	_host = FakeSession.new()
	_host.list = [_p(0, "Owen", "Riverfolk", true, true, true), _p(1, "Mia", "Stonehold", true),
		_p(2, "Leo", "Ashen Clans", false)]
	_client = FakeSession.new()
	_client.role = "client"
	_client.my_pid = 1
	_client.code = ""
	_client.list = [_p(0, "Owen", "Riverfolk", true, false, true), _p(1, "Mia", "Stonehold", true, true),
		_p(2, "Leo", "Ashen Clans", false), _p(3, "Ana", "Tidewater", true)]

func _game_steps(tag: String) -> void:
	_q.append([0.1, func(): _start_roster()])
	_q.append([1.0, func(): _join("Ana")])
	_q.append([0.6, func(): _shot("chip_%s" % tag)])
	_q.append([0.1, func(): _open_panel(_host)])
	_q.append([0.6, func(): _shot("panel_host_%s" % tag)])
	_q.append([0.1, func(): _open_panel(_client)])
	_q.append([0.6, func(): _shot("panel_client_%s" % tag)])
	_q.append([0.1, func(): _close_panel()])
	_q.append([0.1, func(): _open_overview()])
	_q.append([0.6, func(): _shot("overview_mp_%s" % tag)])
	_q.append([0.1, func(): _close_overview()])

func _hud():
	return main.hud if main != null and "hud" in main and main.hud != null else null

func _start_roster() -> void:
	var h = _hud()
	if h == null or not h.has_method("bind_session"):
		_skip("chip", "no HUD with bind_session")
		return
	if main.has_method("set_hand"):
		main.set_hand("")                  # no build ghost in the shots
	if main.sim != null and "events" in main.sim:
		main.sim.events.clear()
	_sessions()                            # fresh sessions per size: the join toast shows again
	h.bind_session(_host)

func _join(nm: String) -> void:
	if _host == null:
		return
	if main.sim != null and "events" in main.sim:
		main.sim.events.clear()
	_host.list.append(_p(3, nm, "Tidewater", true))
	_host.roster_changed.emit()            # the HUD toasts "<name> joined" and redraws the chip
	print("MP UI toast '%s', chip '%s'" % [_hud()._toast, _hud().players_chip.label.text])

func _open_panel(s) -> void:
	var h = _hud()
	if h == null or s == null:
		_skip("panel", "no HUD / session")
		return
	var p = PlayersPanel.shared(h)
	if s == _host:
		h.open_players()                   # the chip's click path
	else:
		p.open(s)
	print("MP UI panel role=%s rows=%d host_box=%s" % [s.role, p.rows.size(), p.host_box.visible])

func _close_panel() -> void:
	var p = PlayersPanel.find(main)
	if p != null:
		p.close()

## The Colony overview with a live session bound: its header shows the Players button (multiplayer only).
func _open_overview() -> void:
	if main == null or not ("overview" in main) or main.overview == null or _host == null:
		_skip("overview_mp", "no overview / session")
		return
	Contract.bind_net(_host)
	main.overview.open(main.sim)
	print("MP UI overview players_btn visible=%s" % main.overview.players_btn.visible)

func _close_overview() -> void:
	if main != null and "overview" in main and main.overview != null:
		main.overview.close()
	Contract.unbind_net()
