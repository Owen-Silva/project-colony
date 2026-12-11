extends SceneTree
## Survival HUD / notice screenshots (lane fix-hud2, qa-1210), each at 1280x720, 1366x768, 1920x1080, 2560x1440
## ("<name>_<height>.png"):
##   starter        the first-run Controls card (5 lines + "More keys")
##   full           the same card expanded (every key)
##   storage        STORAGE FULL with its "Place storage" button (card closed)
##   storage_card   STORAGE FULL + the starter card + a "Saved" toast (the 1366x768 overlap QA found)
##   stage          a stage-up: the research toast plus the "Stage 3 reached" card, through the real alerts poll
##   youare         "You are Ana, blue" after binding a fake shared-world session (HUD only; the sim stays solo)
##   join           a friend joining: the roster toast with the name in the player's colour
## Every shot logs "HUD2 SHOT <name> <size>"; a step that cannot run logs "HUD2 SKIP <name> <why>".
## Usage: <godot> --path . --resolution 1280x720 -s tools/qa/hud2_shots.gd -- --no-title --out=DIR
## Cloud: tools/qa/cloud_hud2_shots.sh
## Lane v021-topbar: --topbar shoots the top bar instead ("tb_<early|late>_<town|grid|short|map>_<height>.png" at
## 1280x720, 1366x768, 1920x1080): early = the starting colony (4 goods), late = the dev-only Developed city (20+ goods,
## exchange open); grid = the ticker clicked open, short = stone at 0 (a red pin), map = the M map. Each logs
## "HUD2 TOPBAR <name> bar=<rect> card=<rect> side=<rects> hit=<overlaps>" (bar vs the clock card and the right column).

const SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const TB_SIZES := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080)]
const Defs = preload("res://sim/defs.gd")
const DevBuild = preload("res://game/dev_build.gd")
const HostColony = preload("res://sim/citizens/host_colony.gd")
const UiApi = preload("res://sim/citizens/ui_api.gd")

class FakeSession extends RefCounted:
	signal roster_changed
	signal pings_changed
	var role := "host"
	var my_pid := 1
	var list: Array = []
	func world_title() -> String:
		return "Maple Hollow"
	func players_info() -> Array:
		return list.duplicate(true)
	func kick(_pid: int) -> String:
		return ""
	func ban(_pid: int) -> String:
		return ""
	func rotate_code() -> String:
		return "MAPLE-4821"

var main
var out := "shots"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _stock: Array = []
var _sess: FakeSession
var _stage_base := -1
var _unl_base := {}
var _tech_id := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	if OS.get_cmdline_user_args().has("--topbar"):
		DevBuild.force_dev_starts = true
		main = load("res://main.tscn").instantiate()
		root.add_child(main)
		_topbar()
		return
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, func(): print("HUD2 window %s" % root.get_window().size)])
	for i in SIZES.size():
		var sz: Vector2i = SIZES[i]
		var tag := str(sz.y)
		_q.append([0.2, func(): root.get_window().size = sz])
		_q.append([1.0, func(): print("HUD2 window %s (asked %s)" % [root.get_window().size, sz])])
		_steps(tag)
	_q.append([0.3, func(): print("HUD2 DONE")])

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
	img.save_png("%s/%s.png" % [out, name])
	print("HUD2 SHOT %s %s" % [name, img.get_size()])

func _sh():
	return main.get("hud_survival")

func _steps(tag: String) -> void:
	_q.append([0.1, func(): _sh().show_help()])
	_q.append([0.6, func(): _shot("starter_%s" % tag)])
	_q.append([0.1, func(): _sh().set_help_full(true)])
	_q.append([0.6, func(): _shot("full_%s" % tag)])
	_q.append([0.1, func(): _sh().close_help(); _fill(true)])
	_q.append([0.6, func(): _fill(true); _shot("storage_%s" % tag)])
	_q.append([0.1, func(): _sh().show_help(); main.hud.toast("Saved")])
	_q.append([0.5, func(): _fill(true); _shot("storage_card_%s" % tag)])
	_q.append([0.1, func(): _sh().close_help(); _fill(false)])
	_q.append([0.3, func(): _stage_up(tag)])
	_q.append([0.8, func(): _shot("stage_%s" % tag)])
	_q.append([0.1, func(): _you_are()])
	_q.append([0.8, func(): _shot("youare_%s" % tag)])
	_q.append([0.1, func(): _join()])
	_q.append([0.6, func(): _shot("join_%s" % tag)])
	_q.append([0.1, func(): main.hud.bind_session(null); main.hud.notice_box.visible = false; main.hud._notice_until = 0])

## Storage at capacity (a shot-only stock edit, restored after).
func _fill(on: bool) -> void:
	var c = main.sim.colony
	if _stock.is_empty():
		_stock = c.stock.duplicate()
	if on:
		var free: int = c.storage_free()
		if free > 0:
			c.stock[0] += free
	else:
		for r in _stock.size():
			c.stock[r] = _stock[r]
		_stock = []

## The real alerts poll: one tech researched moves the colony to stage 3 (shot-only sim edit). Later sizes put the
## baseline back to before it, so the same stage-up shows again.
func _stage_up(tag: String) -> void:
	var a = main.get_node_or_null("Alerts")
	if a == null:
		print("HUD2 SKIP stage_%s no Alerts node" % tag)
		return
	a.auto_poll = false
	if a.timer != null:
		a.timer.stop()
	var c = main.sim.colony
	if _stage_base < 0:
		a.prime()
		_stage_base = a.stage
		_unl_base = a._unl.duplicate()
		for nd: Dictionary in load("res://sim/tech.gd").NODES:
			if c.tech.available(String(nd.id)):
				_tech_id = String(nd.id)
				break
		if _tech_id == "":
			print("HUD2 SKIP stage_%s no tech open" % tag)
			return
		c.tech.done[_tech_id] = true
	else:
		a.stage = _stage_base
		a._unl = _unl_base.duplicate()
		main.hud.toast("Research complete: %s." % c.tech.name_of(_tech_id))
	a._last_sound_ms = -1000000
	a.poll()
	print("HUD2 STAGE from %d: %s | toast %s" % [_stage_base, a.last_stage_text, a.last_toast])

func _you_are() -> void:
	_sess = FakeSession.new()
	_sess.list = [
		{"pid": 0, "name": "Owen", "civ": "Northwatch", "color": 0, "online": true, "me": false, "host": true},
		{"pid": 1, "name": "Ana", "civ": "Maple Hollow", "color": 1, "online": true, "me": true},
		{"pid": 2, "name": "Leo", "civ": "Red Dunes", "color": 2, "online": false, "me": false},
	]
	main.hud.bind_session(_sess)
	print("HUD2 NOTICE %s" % main.hud.notice_text)

func _join() -> void:
	_sess.list[2]["online"] = true
	_sess.list.append({"pid": 3, "name": "Mia", "civ": "Fernreach", "color": 3, "online": true, "me": false})
	_sess.roster_changed.emit()
	print("HUD2 TOAST %s" % main.hud._toast)

## Lane v021-topbar: the top bar early (start colony) and late (Developed city), town / grid / shortage / M map.
func _topbar() -> void:
	_q.append([3.0, func(): main.mouse_override = Vector2(-4000, -4000)])
	for era in ["early", "late", "jobs"]:
		if era == "late":
			_q.append([0.2, func(): _land_city()])
			_q.append([3.0, func(): pass])
		if era == "jobs":                 # the same city with wage jobs on: the people row + storage / approval row
			_q.append([0.2, func(): _land_city(true)])
			_q.append([3.0, func(): pass])
		for sz: Vector2i in TB_SIZES:
			var tag := "%s_%%s_%d" % [era, sz.y]
			_q.append([0.2, func(): root.get_window().size = sz])
			_q.append([1.2, func(): _tb_shot(tag % "town")])
			_q.append([0.1, func(): main.hud_colony.toggle_grid(true)])
			_q.append([0.6, func(): _tb_shot(tag % "grid"); main.hud_colony.toggle_grid(false)])
			if era == "jobs":
				continue
			_q.append([0.1, func(): _short(true)])
			_q.append([0.8, func(): _tb_shot(tag % "short"); _short(false)])
			_q.append([0.1, func(): main.open_map()])
			_q.append([1.0, func(): _tb_shot(tag % "map"); main.close_map()])
	_q.append([0.3, func(): print("HUD2 DONE")])

func _land_city(jobs := false) -> void:
	var meta: Dictionary = main.world_store.create_world("Topbar city" + (" jobs" if jobs else ""), 4242, Defs.Difficulty.CHILL, "")
	meta["dev_start"] = "city"
	main.world_store.save_meta(meta)
	var was = main.prefs.get("jobs") if main.prefs != null else null
	if jobs and was != null:
		main.prefs.set("jobs", true)
	var err: String = main._land_new_world(String(meta.id))
	if jobs and was != null:
		main.prefs.set("jobs", was)
	if jobs:
		HostColony.jobs_after_load(main.sim, true)
		print("HUD2 TOPBAR jobs on=%s" % str(UiApi.jobs_on(main.sim)))
	if main.title != null:
		main.title.visible = false
	main.mouse_override = Vector2(-4000, -4000)
	var s = main.sim
	var e = s.colony.econ
	print("HUD2 TOPBAR city err='%s' open=%s" % [err, str(e != null and e.exchange.open())])

## Stone at 0 for one shot (a red pin), restored after.
func _short(on: bool) -> void:
	var c = main.sim.colony
	if on:
		_stock = c.stock.duplicate()
		c.stock[Defs.Res.STONE] = 0
	elif not _stock.is_empty():
		for r in _stock.size():
			c.stock[r] = _stock[r]
		_stock = []
	main.hud_colony._tick_next = 0

func _tb_shot(name: String) -> void:
	var h = main.hud_colony
	var bar: Rect2 = h._res_bar.get_global_rect()
	var card := Rect2()
	if _sh() != null and _sh().has_method("card_rect"):
		card = _sh().card_rect()
	var side: Array = h.side_rects()
	side.append(h.badge_rect())
	var mm = main.get("minimap")
	if mm is Control and mm.is_visible_in_tree():
		side.append(mm.get_global_rect())
	var hits: Array = []
	if card.size.x > 0 and bar.intersects(card):
		hits.append("card")
	for i in side.size():
		if side[i] is Rect2 and side[i].size.x > 0 and bar.intersects(side[i]):
			hits.append("side%d" % i)
	print("HUD2 TOPBAR %s bar=%s card=%s side=%s hit=%s people='%s' approval='%s' store='%s' shown=%d pinned=%s quotes=%d" % [
		name, bar, card, side, hits, h.res_label.text, h.cit_label.text if h.cit_label.visible else "",
		h._store_label.text if h._store_label.visible else "", h.tick_shown.size(), h.pinned, h.tick_quotes.size()])
	_shot("tb_" + name)
