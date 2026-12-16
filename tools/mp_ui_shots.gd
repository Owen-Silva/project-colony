extends SceneTree
## Multiplayer UI screenshots (lane mp-ui-s4), every shot at 1920x1080 and 1280x720 ("<name>_1080/_720.png"), the
## title pages also at 1366x768 and 2560x1440 ("title_<page>_768/_1440.png"):
##   --phase=title (the title screen up):
##     home_<id>             (a) each home design (6 + basic) on a top layer, show_multiplayer = true when the
##                           design has that property (set before add_child, as the title will)
##     title_<page>          (b) the title's "multiplayer" and "names" pages when they exist (preview_recent([...])
##                           first when the title has it); a missing page logs "MP UI SKIP <name> <why>"
##     title_multiplayer_claim  the multiplayer page with the Join column's claim code filled in (Move to new PC)
##   --phase=game (pass --no-title too: straight into a game):
##     chip                  (d) the HUD players chip on a fake 4-player roster (one offline) plus a join toast
##     panel_host            (c) the Players panel, host view (Kick / Ban / invite code)
##     panel_claim           the host's panel after "Move to new PC" on Leo: the Claims row (code, Copy, Cancel)
##     panel_client          (c) the same roster seen by a client (no host buttons)
##     overview_mp           the Colony overview's Players button (multiplayer only)
##     tab_list_2p / _6p     the hold-` players list with ping (lane ping-list): host + 1 friend; a client's view of
##                           6 colonies (mixed pings, one offline, one the world is waiting for)
##     tab_hold_4p           Tab HELD in multiplayer through main's real key path: 4 players online (host view, one
##                           the world waits for); People stays shut. tab_tap_mp: a Tab tap in multiplayer (no
##                           People, list gone after release). tab_tap_people_sp: single player, a Tab tap opens People.
##                           Each step logs "MP UI TABCHECK PASS|FAIL <what>".
##                           --tabhold: the game phase shoots only these; --sizes=WxH,WxH overrides the sizes.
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
	signal pings_changed
	var role := "host"
	var world := "Maple Hollow"
	func world_title() -> String:
		return world
	var code := "MAPLE-4821"
	var my_pid := 0
	var list: Array = []
	func players_info() -> Array:
		var out := list.duplicate(true)
		for p in out:
			p["claim"] = String(claims.get(int(p["pid"]), "")) if role == "host" else ""
		return out
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return code
	var claims := {}                                     # pid -> claim code (Move to new PC)
	func new_claim(pid: int) -> String:
		claims[pid] = "KQ7R-M2XH"
		roster_changed.emit()
		return ""
	func claim_info(pid: int) -> Dictionary:
		return {"code": claims[pid], "expires": 0} if claims.has(pid) else {}
	func cancel_claim(pid: int) -> String:
		claims.erase(pid)
		roster_changed.emit()
		return ""

const SIZES := [Vector2i(1920, 1080), Vector2i(1280, 720)]
## Title phase only: the title pages (not the home designs) also at these sizes ("title_<page>_768/_1440.png").
const TITLE_EXTRA_SIZES := [Vector2i(1366, 768), Vector2i(2560, 1440)]

var main
var out := "shots"
var phase := "title"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _holder: CanvasLayer
var _host: FakeSession
var _client: FakeSession
var _tab2: FakeSession
var _tab6: FakeSession
var _tab4: FakeSession
var _tabhold_only := false
var _sizes: Array = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
		elif a.begins_with("--phase="):
			phase = a.substr(8)
		elif a == "--tabhold":
			_tabhold_only = true
		elif a.begins_with("--sizes="):
			for wh in a.substr(8).split(","):
				var p := wh.split("x")
				if p.size() == 2:
					_sizes.append(Vector2i(int(p[0]), int(p[1])))
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): print("MP UI phase %s, window %s" % [phase, root.get_window().size])])
	var sizes: Array = SIZES + (TITLE_EXTRA_SIZES if phase == "title" else [])
	if not _sizes.is_empty():
		sizes = _sizes
		_q.append([0.2, func(): root.get_window().size = _sizes[0]])
		_q.append([1.0, func(): print("MP UI window %s (asked %s)" % [root.get_window().size, _sizes[0]])])
	for i in sizes.size():
		var sz: Vector2i = sizes[i]
		var tag := str(sz.y)
		if i > 0:
			_q.append([0.2, func(): root.get_window().size = sz])
			_q.append([1.0, func(): print("MP UI window %s (asked %s)" % [root.get_window().size, sz])])
		if phase == "title":
			_title_steps(tag, i >= SIZES.size())
		elif _tabhold_only:
			_tab_hold_steps(tag)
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

func _title_steps(tag: String, pages_only := false) -> void:
	for page in ["multiplayer", "names"]:
		_q.append([0.3, func(): _show_title_page(page, tag)])
		_q.append([0.9, func(): _shot_title_page(page, tag)])
		if page == "multiplayer":
			_q.append([0.1, func(): _set_claim_text("KQ7R-M2XH")])
			_q.append([0.5, func(): _shot_title_page("multiplayer", tag, "title_multiplayer_claim_%s" % tag)])
			_q.append([0.1, func(): _set_claim_text("")])
	if pages_only:
		return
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
		var now := int(Time.get_unix_time_from_system())
		t.preview_recent([                  # ui/mp_recent.gd's format: {code, world, host, url, t}, newest first
			{"code": "MPHW-4823", "world": "Maple Hollow", "host": "Owen", "url": "ws://192.168.1.20:7777", "t": now - 600},
			{"code": "FRST-7XQ2", "world": "", "host": "Mia", "url": "ws://192.168.1.31:7777", "t": now - 86400},
			{"code": "DNES-9K4V", "world": "Red Dunes", "host": "Leo", "url": "ws://192.168.1.44:7777", "t": now - 172800},
			{"code": "NRTH-W8PA", "world": "Northwatch Frontier", "host": "Alexandrina", "url": "ws://10.0.0.7:7777",
				"t": now - 604800},
		])
	else:
		_skip("preview_recent_%s" % tag, "the title has no preview_recent()")
	t.show_page(page)

func _shot_title_page(page: String, tag: String, shot_name := "") -> void:
	if _title_has(page):
		_shot(shot_name if shot_name != "" else "title_%s_%s" % [page, tag])

## The Join column's claim code box (Move to new PC), when the title has one.
func _set_claim_text(text: String) -> void:
	var t = _title()
	var f = t.find_child("ClaimCode", true, false) if t != null else null
	if f is LineEdit:
		(f as LineEdit).text = text
		var box = t.get("_claim_box")             # v021-mp-menu: the claim box opens from "Moving to a new PC, or adding one?"
		if box is Control and (box as Control).visible != (text != "") and t.has_method("toggle_claim"):
			t.toggle_claim()
	elif text != "":
		_skip("title_multiplayer_claim", "the title has no ClaimCode field")

func _show_design(id: String) -> void:
	_drop_holder()
	# "basic" is the hidden fallback: load_design("basic") resolves to the default design, so instance it directly.
	var d: Node = (load(HomeLoader.BASIC) as PackedScene).instantiate() if id == HomeLoader.FALLBACK_ID \
		else HomeLoader.load_design(id)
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

static func _p(pid: int, nm: String, civ: String, on: bool, me := false, host := false, ms := -1, late := false) -> Dictionary:
	return {"pid": pid, "name": nm, "civ": civ, "color": pid, "online": on, "host": host, "me": me, "banned": false,
		"ping": ms if on else -1, "late": late}

func _sessions() -> void:
	_host = FakeSession.new()
	_host.list = [_p(0, "Owen", "Riverfolk", true, true, true), _p(1, "Mia", "Stonehold", true, false, false, 48),
		_p(2, "Leo", "Ashen Clans", false)]
	_client = FakeSession.new()
	_client.role = "client"
	_client.my_pid = 1
	_client.code = ""
	_client.list = [_p(0, "Owen", "Riverfolk", true, false, true), _p(1, "Mia", "Stonehold", true, true, false, 48),
		_p(2, "Leo", "Ashen Clans", false), _p(3, "Ana", "Tidewater", true, false, false, 312)]
	_tab2 = FakeSession.new()                       # the hold-` list, host view: me + one friend
	_tab2.list = [_p(0, "Owen", "Riverfolk", true, true, true), _p(1, "Mia", "Stonehold", true, false, false, 48)]
	_tab4 = FakeSession.new()                       # lane mp-ux: Tab held, host view, 4 online, Ana stalling
	_tab4.list = [_p(0, "Owen", "Riverfolk", true, true, true), _p(1, "Mia", "Stonehold", true, false, false, 48),
		_p(4, "Kai", "Emberfall", true, false, false, 172), _p(3, "Ana", "Tidewater", true, false, false, 312, true)]
	_tab6 = FakeSession.new()                       # client view (me = Mia): mixed pings, one offline, one stalling
	_tab6.role = "client"
	_tab6.my_pid = 1
	_tab6.code = ""
	_tab6.list = [_p(0, "Owen", "Riverfolk", true, false, true), _p(1, "Mia", "Stonehold", true, true, false, 48),
		_p(2, "Leo", "Ashen Clans", false), _p(3, "Ana", "Tidewater", true, false, false, 312, true),
		_p(4, "Kai", "Emberfall", true, false, false, 172), _p(5, "Alexandrina", "Northwatch Frontier", true, false, false, 95)]

func _game_steps(tag: String) -> void:
	_q.append([0.1, func(): _start_roster()])
	_q.append([1.0, func(): _join("Ana")])
	_q.append([0.6, func(): _shot("chip_%s" % tag)])
	_q.append([0.1, func(): _open_panel(_host)])
	_q.append([0.6, func(): _shot("panel_host_%s" % tag)])
	_q.append([0.1, func(): _host.new_claim(2)])     # Leo is on a new PC: the host makes him a claim code
	_q.append([0.6, func(): _shot("panel_claim_%s" % tag)])
	_q.append([0.1, func(): _host.cancel_claim(2)])
	_q.append([0.1, func(): _open_panel(_client)])
	_q.append([0.6, func(): _shot("panel_client_%s" % tag)])
	_q.append([0.1, func(): _close_panel()])
	_q.append([0.1, func(): _open_overview()])
	_q.append([0.6, func(): _shot("overview_mp_%s" % tag)])
	_q.append([0.1, func(): _close_overview()])
	_q.append([0.1, func(): _show_tab(_tab2)])
	_q.append([0.6, func(): _shot("tab_list_2p_%s" % tag)])
	_q.append([0.1, func(): _show_tab(_tab6)])
	_q.append([0.6, func(): _shot("tab_list_6p_%s" % tag)])
	_q.append([0.1, func(): _show_tab(null)])

## Lane mp-ux: Tab through main's own key handler (as a real press), the list's own timer shows it, then the release.
## v021-fixup: main.gd KEY_TAB. Multiplayer (a session bound): hold Tab = the players list, gone on release; a tap
## never opens People. Single player (no session): a Tab tap toggles People. Each step logs "MP UI TABCHECK".
func _tab_hold_steps(tag: String) -> void:
	_q.append([0.1, func(): _start_roster()])
	_q.append([0.1, func(): _hud().bind_session(_tab4)])
	_q.append([0.3, func(): _tab_key(true)])
	_q.append([0.6, func(): _tab_check("mp hold: list shown, People shut", _tab_shown() and not _people_open())])
	_q.append([0.0, func(): _shot("tab_hold_4p_%s" % tag)])
	_q.append([0.05, func(): _tab_key(false)])
	_q.append([0.3, func(): _tab_check("mp release: list gone, People shut", not _tab_shown() and not _people_open())])
	_q.append([0.1, func(): _tab_key(true)])
	_q.append([0.05, func(): _tab_key(false)])
	_q.append([0.6, func(): _tab_check("mp tap: People stays shut", not _tab_shown() and not _people_open())])
	_q.append([0.0, func(): _shot("tab_tap_mp_%s" % tag)])
	_q.append([0.1, func(): _show_tab(null)])          # single player: no session on the HUD
	_q.append([0.3, func(): _tab_key(true)])
	_q.append([0.05, func(): _tab_key(false)])
	_q.append([0.6, func(): _tab_check("sp tap: People opens, no list", _people_open() and not _tab_shown())])
	_q.append([0.0, func(): _shot("tab_tap_people_sp_%s" % tag)])
	_q.append([0.1, func(): _tab_key(true)])           # People open: Tab again closes it
	_q.append([0.05, func(): _tab_key(false)])
	_q.append([0.4, func(): _tab_check("sp tap again: People closes", not _people_open())])

func _tab_shown() -> bool:
	return _hud() != null and _hud().tab_list != null and bool(_hud().tab_list.shown)

func _people_open() -> bool:
	return main.menus.open_slot() == main.menus.slot_of("people")

func _tab_check(what: String, ok: bool) -> void:
	print("MP UI TABCHECK %s %s (list shown=%s people_open=%s)" % ["PASS" if ok else "FAIL", what, _tab_shown(), _people_open()])

func _tab_key(down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = KEY_TAB
	e.keycode = KEY_TAB
	e.pressed = down
	root.push_input(e)
	print("MP UI tab %s: list shown=%s people_open=%s" % ["down" if down else "up", _tab_shown(), _people_open()])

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

## The hold-` players list (ui/tab_list.gd) on a fake session, as if the key were held; null = hide, back to none.
func _show_tab(s) -> void:
	var h = _hud()
	if h == null or not ("tab_list" in h) or h.tab_list == null:
		_skip("tab_list", "no HUD tab_list")
		return
	h.bind_session(s)
	if s != null:
		h.tab_list.show_list()
		print("MP UI tab_list rows=%d shown=%s title='%s' count='%s'" % [h.tab_list.rows.size(), h.tab_list.shown,
			h.tab_list.title_label.text, h.tab_list.count_label.text])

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
