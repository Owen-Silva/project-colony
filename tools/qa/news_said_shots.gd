extends SceneTree
## Lane news-said: the war cards by night at SIZES ("ns_<name>_<width>.png"):
##   warn   a civ's warning, a small message up beside it      desk   the Diplomacy desk its button opened (a new card waits)
##   war    that card, the desk closed                         army   the army on the road      map   where its Show leads
## A real feud on a real world (tests/test_civ_war.gd), the game's own alert poll, real clicks. "NSS ok|FAIL" lines, then
## "NSS SUMMARY pass=.. fail=..". LOOK at the pictures. Cloud: tools/qa/cloud_news_said_shots.sh

const Defs = preload("res://sim/defs.gd")
const Diplo = preload("res://sim/civs/diplo.gd")
const CivWar = preload("res://sim/civs/civ_war.gd")
const TW = preload("res://tests/test_civ_war.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1024, 768), Vector2i(393, 852)]

var main
var out := "shots"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _pass := 0
var _fail := 0
var _cid := -1
var _nm := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, _boot])
	for sz: Vector2i in SIZES:
		_steps(sz)
	_q.append([0.2, func(): print("NSS SUMMARY pass=%d fail=%d" % [_pass, _fail])])

func _process(d: float) -> bool:
	_t += d
	if not _q.is_empty() and _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func check(cond: bool, what: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	print("NSS %s %s" % ["ok" if cond else "FAIL", what])

func _alerts():
	return main.get_node("Alerts")

func _row() -> Array:
	return main.sim.diplo._row(main.sim, _cid, 0)

func _boot() -> void:
	var w: Array = TW._world(self)
	var s = w[0]
	_cid = w[1]
	TW._anger(s, _cid)
	check(TW._go(self, s, s.tick + 12 * Defs.DAY_TICKS, _cid, CivWar.St.MARCH), "an army is on the road")
	for i in 20:                          # deep night over this town (its own sun time)
		s.day_time = (Defs.DAY_TICKS * 85 / 100 + i * Defs.DAY_TICKS / 20) % Defs.DAY_TICKS
		if s.is_night_at(s.colony.home.x) and s.is_night_at(posmod(s.colony.home.x, Defs.WORLD_W)):
			break
	main._attach(s, true)
	s.paused = true
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	_alerts().poll()
	_nm = _alerts()._name(s, _cid)

func _steps(sz: Vector2i) -> void:
	var w := str(sz.x)
	_q.append([0.3, func(): root.get_window().size = sz; _clear()])
	_q.append([1.2, _warn])
	_q.append([0.6, func(): _card("warn_" + w, "warns you", true)])
	_q.append([0.1, _press])
	_q.append([0.6, func():
		check(main.civ_desk != null and main.civ_desk.is_open() and main.civ_desk.civs.cid == _cid, w + ": the button opened the desk at that civ")
		_war()])
	_q.append([0.6, func():
		_shot("desk_" + w)
		check(not main.hud.notice_box.visible and main.hud.cards_waiting().size() + (1 if not main.hud._card.is_empty() else 0) == 1, w + ": the war card waits for the desk")
		check(main.hud.toast_box.visible, w + ": the small message is up: " + main.hud.toast_text())])
	_q.append([0.1, func(): main.civ_desk.close()])
	_q.append([0.6, func(): _card("war_" + w, "declared war on you", false)])
	_q.append([0.1, func(): _clear(); _alerts()._march.clear(); _alerts().poll()])
	_q.append([0.6, func(): _card("army_" + w, "army is coming", false)])
	_q.append([0.1, _press])
	_q.append([1.0, func():
		_shot("map_" + w)
		check(main.map_view.visible, w + ": the map is open")])
	_q.append([0.1, func(): main.press_menu(main.menus.slot_of("map"))])

func _clear() -> void:
	main.hud.clear_news()
	main.hud._notice_until = 1
	main.hud._toast_until = 0

func _warn() -> void:
	_row()[Diplo.WAR] = 0
	_row()[Diplo.WARN] = 0
	_alerts().poll()
	_clear()
	_row()[Diplo.WARN] = main.sim.tick
	main.sim.event("%s warns you: make it right within a day, or it is war." % _nm, 0)
	main.sim.event("The offer from %s ran out." % _nm, 0)
	_alerts().poll()

func _war() -> void:
	_row()[Diplo.WARN] = 0
	_row()[Diplo.WAR] = 1
	main.sim.event("The offer from %s ran out." % _nm, 0)
	_alerts().poll()

func _press() -> void:
	var at: Vector2 = main.hud._notice_btn.get_global_rect().get_center()
	var mv := InputEventMouseMotion.new()
	mv.position = at
	mv.global_position = at
	root.push_input(mv, true)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		e.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		root.push_input(e, true)

## The card: its words, on the screen, clear of the small message, the goal cards and the clock.
func _card(name: String, want: String, toast: bool) -> void:
	_shot(name)
	var hud = main.hud
	var up: bool = hud.notice_box != null and hud.notice_box.is_visible_in_tree()
	check(up and hud.notice_text.contains(want), "%s says '%s'" % [name, hud.notice_text])
	check(hud.toast_box.visible or not toast, "%s: a small message is up too: '%s'" % [name, hud.toast_text()])
	if not up:
		return
	var r: Rect2 = hud.notice_box.get_global_rect()
	check(hud.root.get_global_rect().encloses(r), "%s on the screen: %s in %s" % [name, r, hud.root.get_global_rect()])
	check(r.encloses(hud._notice_btn.get_global_rect()), "%s: the button is inside the card" % name)
	check(not hud.toast_box.visible or not r.intersects(hud.toast_box.get_global_rect()), "%s clear of the message" % name)
	check(not r.intersects(_alerts().goal_ui.placed), "%s clear of the goals" % name)
	check(not r.intersects(main.hud_survival.card_rect()), "%s clear of the clock" % name)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/ns_%s.png" % [out, name])
	print("NSS SHOT %s %dx%d" % [name, img.get_width(), img.get_height()])
