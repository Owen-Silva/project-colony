extends SceneTree
## Lane playfix-1222 screenshots in the real game, citizens on, at 1280x720 and 1920x1080 ("pf_<name>_<height>.png"):
##   breath      short of breath with the goal cards up (1)    health   cold at full health and hurt colonists (5)
##   night       the People line at night (4)                   rules    a smelter's rules above the Locked line (8)
##   folded      day 3: the goal cards folded by themselves      opened   the same after a real click on Goals
## Run: tools/qa/cloud_playfix.sh. Judge by "PF SUMMARY pass=N fail=0", then LOOK at the pictures.

const Defs = preload("res://sim/defs.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080)]

var main
var out := "shots"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _pass := 0
var _fail := 0
var _smelter := -1

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	load("res://sim/sim.gd").citizens_new_worlds = true
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	_q.append([3.0, _boot])
	for sz: Vector2i in SIZES:
		_steps(sz)
	_q.append([0.2, func(): print("PF SUMMARY pass=%d fail=%d" % [_pass, _fail])])

func _process(d: float) -> bool:
	_t += d
	if not _q.is_empty() and _t >= float(_q[0][0]):
		var step: Callable = _q.pop_front()[1]
		_t = 0.0
		step.call()
	return _q.is_empty()

func _ok(cond: bool, what: String) -> void:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	print("PF %s %s" % ["ok" if cond else "FAIL", what])

func _boot() -> void:
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	var a = main.get_node_or_null("Alerts")
	if a != null and a.goal_ui == null:
		a.poll()
	main.sim.paused = true               # the clock stands still: each picture sets its own hour

func _ui():
	return main.get_node("Alerts").goal_ui

func _steps(sz: Vector2i) -> void:
	var h := str(sz.y)
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4))])
	_q.append([1.0, func(): main.prefs.goals_open = []; main.sim.day = 2; main.sim.hero_air = Defs.HERO_BREATH_TICKS * Defs.BREATH_REFILL_TICKS / 2])
	_q.append([1.0, func(): _breath(h)])
	_q.append([0.1, func(): main.sim.hero_air = 0; main.sim.hero_cold = 90; _hurt(true)])
	_q.append([0.8, func(): _shot("health_" + h)])
	_q.append([0.1, func(): _hurt(false); main.sim.hero_cold = 0; _asleep(true); main.sim.day_time = Defs.NIGHT_START + 20])
	_q.append([1.0, func(): _shot("night_" + h)])
	_q.append([0.1, func(): _asleep(false); main.sim.day_time = Defs.DAY_TICKS / 4; main.sim.day = 3])
	_q.append([0.8, func(): _shot("folded_" + h); _ok(_goals_btn() != null and _goals_btn().is_visible_in_tree(), "%s day 3: folded (%s)" % [h, _ui().shown])])
	_q.append([0.1, func(): _click(_goals_btn())])
	_q.append([0.8, func(): _shot("opened_" + h); _ok(_ui().shown in ["strip", "panel"] and _ui().offered.size() == 3, "%s: a click on Goals opens the cards (%s)" % [h, _ui().shown])])
	_q.append([0.1, _rules])
	_q.append([0.6, func(): _shot("rules_" + h); _rules_ok(h); main.deselect()])

func _breath(h: String) -> void:
	var b: Control = main.hud_survival.breath_bar
	_ok(b.is_visible_in_tree(), "%s: the breath bar shows" % h)
	_ok(_ui().placed.has_area() and not _ui().placed.intersects(b.get_global_rect()),
		"%s: goals %s (%s) keep off the breath bar %s" % [h, _ui().placed, _ui().shown, b.get_global_rect()])
	_shot("breath_" + h)

func _hurt(on: bool) -> void:
	for i in mini(3, main.sim.colony.agents.size()):
		main.sim.colony.agents[i].down = on

var _was: Array = []                # what everybody was doing before the night picture

func _asleep(on: bool) -> void:
	var ags: Array = main.sim.colony.agents
	for i in ags.size():
		if on:
			_was.append(ags[i].task)
			ags[i].task = {"k": "shelter"}
		else:
			ags[i].task = _was[i]
	if not on:
		_was = []

func _rules() -> void:
	var s = main.sim
	if _smelter < 0:
		var b: Dictionary = s.colony._new_building("smelter", s.hero_tile().x + 5, s.hero_tile().y + 2)
		b.done = true
		s.colony._add_building(b)
		s.colony.tech.unlock("work_orders")
		_smelter = int(b.id)
	main.select_building(_smelter)

func _rules_ok(h: String) -> void:
	var ap = main.hud_colony.auto
	_ok(ap.is_visible_in_tree() and ap.lock_summary.visible, "%s: the rules show: '%s'" % [h, ap.lock_summary.text])
	_ok(ap.rows.target.get_global_rect().end.y <= ap.lock_summary.get_global_rect().position.y + 0.5, "%s: Stop at stands above the Locked line" % h)
	_ok(ap.rows.prio.get_global_rect().end.y <= ap.lock_summary.get_global_rect().position.y + 0.5, "%s: Priority stands above the Locked line" % h)

## The folded cards' button: alone, or under the first steps card.
func _goals_btn() -> Control:
	if _ui().shown == "wait":
		return _ui().wait_btn
	return _ui().col.find_child("GoalsUnder", true, false)

func _click(c: Control) -> void:
	if c == null:
		return
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = c.get_global_rect().get_center()
		e.global_position = e.position
		root.push_input(e)

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/pf_%s.png" % [out, name])
	print("PF SHOT %s %dx%d" % [name, img.get_width(), img.get_height()])
