extends SceneTree
## Lane first-hour: the pictures of a new player's first hour at SIZES ("fh_<name>_<height>.png"):
##   cards    the goal cards of a fresh town     folded  day 3: the cards folded to the "Next: ..." button
##   stage    the "Stage 2 reached" card         fire    the fire card
##   robbed   the robbery card                   cover   the loading cover with its note
## The cards come from the game's own alert poll (a home finished, set alight, a raid walking off with loot). The clock
## stands still. "FHS ok|FAIL" lines, "FHS SUMMARY pass=.. fail=.." at the end; then LOOK at the pictures.
## Cloud: tools/qa/cloud_first_hour.sh

const Hazards = preload("res://sim/hazards.gd")
const Raids = preload("res://sim/army/raids.gd")
const LandingCover = preload("res://game/landing_cover.gd")
const SIZES := [Vector2i(1920, 1080), Vector2i(1280, 720), Vector2i(1024, 768)]

var main
var out := "shots"
var _q: Array = []                  # [wait seconds, Callable] run in order
var _t := 0.0
var _pass := 0
var _fail := 0
var _home := {}
var _unl := {}
var _cover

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
	_q.append([0.2, func(): print("FHS SUMMARY pass=%d fail=%d" % [_pass, _fail])])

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
	print("FHS %s %s" % ["ok" if cond else "FAIL", what])

func _alerts():
	return main.get_node("Alerts")

func _boot() -> void:
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	main.sim.paused = true
	_alerts().poll()
	_unl = _alerts()._unl.duplicate()
	var c = main.sim.colony
	for r in range(4, 30):
		for at: Vector2i in [Vector2i(r, 0), Vector2i(-r, 0), Vector2i(0, r), Vector2i(0, -r), Vector2i(r, r), Vector2i(-r, -r)]:
			var id: int = c.place("shelter", c.home.x + at.x, c.home.y + at.y) if _home.is_empty() else 0
			for b: Dictionary in c.buildings:
				if id != 0 and int(b.id) == id:
					_home = b
	_ok(not _home.is_empty(), "a shelter site stands")

func _steps(sz: Vector2i) -> void:
	var h := str(sz.y)
	_q.append([0.2, func(): root.get_window().size = sz; Input.warp_mouse(Vector2(sz) - Vector2(4, 4)); _fresh()])
	_q.append([1.2, func(): _shot("cards_" + h); _ok(_alerts().goal_ui.shown in ["strip", "panel"], "%s cards: %s %s" % [h, _alerts().goal_ui.shown, _alerts().goal_ui.offered])])
	_q.append([0.1, func(): _home.done = true])
	_q.append([0.8, func(): _card("stage_" + h, "Stage 2 reached")])
	_q.append([0.1, func(): Hazards.ignite(main.sim.colony, _home, true)])
	_q.append([0.8, func(): _card("fire_" + h, "is on fire!")])
	_q.append([0.1, _rob])
	_q.append([0.8, func(): _card("robbed_" + h, "Bandits robbed your stores!")])
	_q.append([0.1, func(): main.hud.clear_news(); main.hud._notice_until = 1; main.sim.day = 3])
	_q.append([0.8, func(): _shot("folded_" + h); _ok(_alerts().goal_ui.shown == "wait" and _alerts().goal_ui.wait_btn.text.begins_with("Next: "), "%s folded: '%s'" % [h, _alerts().goal_ui.wait_btn.text])])
	_q.append([0.1, _cover_up])
	_q.append([0.4, func(): _shot("cover_" + h); _ok(_cover.visible, "%s the cover shows" % h); _cover.queue_free()])

## Back to a town that just landed: no home, no fire, stage 1, day 1.
func _fresh() -> void:
	_home.done = false
	_home.erase("fire")
	main.sim.day = 1
	main.prefs.goals_open = []
	_alerts().stage = 1
	_alerts()._unl = _unl.duplicate()
	main.hud.clear_news()                   # also the unread card that came back after the fire (news-said)
	main.hud.notice_text = ""

func _rob() -> void:
	_home.erase("fire")
	var rs = main.sim.raids
	var at: Vector2i = main.sim.colony.home
	rs.set_colony(0, at.x, at.y, 1000, 0, 0, false)
	var cid: int = rs.add_camp(at.x + 300, at.y, 0, main.sim.tick)
	var rid: int = rs.next_raid_id
	rs._launch(cid, 0, 4, main.sim.tick, 0, 0, 0, 0, 0, 10000)
	rs.party_add(rid, 0)
	rs.add_loot(rid, 40)
	rs.set_raid_state(rid, Raids.RS_LEAVING)

func _cover_up() -> void:
	_cover = LandingCover.new(main.chunks)
	main.chunks.add_child(_cover)
	_cover.bar.value = 0.4
	_cover.bar.visible = true

## A notice card: its words, on the screen, and clear of the goal cards and the clock.
func _card(name: String, want: String) -> void:
	_shot(name)
	var hud = main.hud
	var up: bool = hud.notice_box != null and hud.notice_box.is_visible_in_tree()
	_ok(up and hud.notice_text.contains(want), "%s says '%s'" % [name, hud.notice_text])
	if not up:
		return
	var r: Rect2 = hud.notice_box.get_global_rect()
	_ok(hud.root.get_global_rect().encloses(r), "%s on the screen: %s in %s" % [name, r, hud.root.get_global_rect()])
	var goals: Rect2 = _alerts().goal_ui.placed
	_ok(not r.intersects(goals), "%s clear of the goals %s" % [name, goals])
	var clock: Rect2 = main.hud_survival.card_rect()
	_ok(not r.intersects(clock), "%s clear of the clock %s" % [name, clock])

func _shot(name: String) -> void:
	var img: Image = root.get_texture().get_image()
	img.save_png("%s/fh_%s.png" % [out, name])
	print("FHS SHOT %s %dx%d" % [name, img.get_width(), img.get_height()])
