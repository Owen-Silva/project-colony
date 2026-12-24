extends SceneTree
## Lane rel-032: what a player READS while the town store holds back goods the families lack, in the real game (main.tscn)
## at SIZES ("sw_<what>_<width>.png"):
##   news  the market's news      home  a family home's site card (logs and planks both held back: the longest words)
##   shop  a family workshop's site card
## The world is made by hand, the words are the game's own. "SW ok|FAIL" lines, then "SW SUMMARY pass=.. fail=..".
## LOOK at the pictures. Cloud: tools/qa/cloud_store_words_shots.sh

const Sim = preload("res://sim/sim.gd")
const Defs = preload("res://sim/defs.gd")
const DC = preload("res://sim/citizens/defs_cit.gd")
const Sandbox = preload("res://sim/sandbox.gd")
const FirstHour = preload("res://tests/test_first_hour.gd")
const QaLib = preload("res://tools/qa/qa_lib.gd")
const SIZES := [Vector2i(1280, 720), Vector2i(568, 320), Vector2i(320, 568)]
const LOGS := Defs.Res.LOGS
const PLANKS := Defs.Res.PLANKS

var main
var qa
var s
var cit
var out := "shots"
var _pass := 0
var _fail := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	DirAccess.make_dir_recursive_absolute(out)
	_run.call_deferred()

func check(cond: bool, what: String) -> bool:
	_pass += 1 if cond else 0
	_fail += 0 if cond else 1
	print("SW %s %s" % ["ok" if cond else "FAIL", what.replace("\n", " / ")])
	return cond

func _site(kind: String, hid: int) -> int:
	var c = s.colony
	for off: Vector2i in c._rings(24):
		if s.placement_error(kind, c.home.x + off.x, c.home.y + off.y) == "":
			var bid: int = int(c.cit_host.cit_place(kind, posmod(c.home.x + off.x, Defs.WORLD_W), c.home.y + off.y, hid))
			cit.hh.plan_kind[hid] = kind
			cit.hh.plan_site[hid] = bid
			cit.hh.plan_state[hid] = DC.Plan.SUPPLYING
			return bid
	return 0

func _run() -> void:
	main = load("res://main.tscn").instantiate()
	root.add_child(main)
	qa = QaLib.new(self, out)
	qa.main = main
	await qa.set_window(SIZES[0])
	await qa.wait(3.0)
	s = FirstHour._world(31)
	Sandbox.setup_new(s, Sandbox.START_TOWN)
	s.step()
	Sandbox.enable(s, false)
	s.colony.instant_build = false
	cit = s.colony.cit
	main._attach(s)
	s.paused = true
	if main.landing_laws != null and main.landing_laws.is_open():
		main.landing_laws.close()
	main.hud_survival.close_help()
	var ids: PackedInt32Array = cit.household_ids()
	for h in [ids[0], ids[1]]:
		for r in [LOGS, PLANKS]:
			if cit.hh.claim(h, r) > 0:
				cit.transfer(h, 0, r, cit.hh.claim(h, r))
	var home := _site("house", ids[0])
	var shop := _site("forager", ids[1])
	check(home > 0 and shop > 0 and not cit.chartered, "both sites stand, no charter")
	FirstHour._set_public(s.colony, PLANKS, 81)
	FirstHour._set_public(s.colony, LOGS, 90)
	cit._short = [[PLANKS, 60, 14]]
	var said: String = cit._store_news("the market's own line", "")
	check(said.contains("only what it has above %d" % cit.store_keeps(PLANKS)), "the news: %s" % said)
	for sz: Vector2i in SIZES:
		await _news(said, sz)
		await _card("home", home, "%d logs and %d planks" % [cit.store_keeps(LOGS), cit.store_keeps(PLANKS)], sz)
		await _card("shop", shop, "lends what the family cannot pay", sz)
	print("SW SUMMARY pass=%d fail=%d" % [_pass, _fail])
	quit()

func _quiet() -> void:
	main.hud.clear_news()
	main.hud._toast_until = 0

func _news(text: String, sz: Vector2i) -> void:
	await qa.set_window(sz)
	await qa.wait(0.6)
	_quiet()
	main.hud.news(Defs.one_words(text), [], 6000)
	await qa.wait(0.5)
	var box: Rect2 = main.hud.toast_box.get_global_rect()
	check(main.hud.toast_box.is_visible_in_tree() and main.hud.toast_text() == Defs.one_words(text), "news at %d is up" % sz.x)
	check(root.get_visible_rect().encloses(box), "news at %d inside the window: %s" % [sz.x, box])
	await qa.shot("sw_news_%d" % sz.x)
	_quiet()

## The site's hover card. The mouse rests on the site; where the HUD of a small window covers it, the card is put up by hand.
func _card(name: String, bid: int, want: String, sz: Vector2i) -> void:
	var b = s.colony.building(bid)
	var cv = main.selection.cit_view
	s.hero_x = posmod(int(b.x) + int(b.w) + 1, Defs.WORLD_W) * Defs.SUB + Defs.SUB / 2
	s.hero_y = (int(b.y) + int(b.h)) * Defs.SUB + Defs.SUB / 2
	s.prev_x = s.hero_x
	s.prev_y = s.hero_y
	main._set_zoom(2.0)
	main.cit_ui.sync()
	await qa.point(Vector2(3, sz.y - 3))
	await qa.wait(1.2)
	var at: Vector2 = main.tile_to_screen(Vector2i(int(b.x) + int(b.w) / 2, int(b.y) + int(b.h) - 1))
	await qa.point(at)
	await qa.wait(1.5)
	var by := "by the mouse"
	if not cv.tip_layer.visible:
		by = "by hand"
		var hit: Dictionary = cv.hover_at(at)
		if not check(not hit.is_empty(), "%s card at %d: the site is under the mouse %s" % [name, sz.x, at]):
			return
		cv._show_tip(hit.text, main._mouse_pos(), hit.what, int(hit.get("own", -2)))
		cv._pin_t = 30.0
		await qa.wait(0.3)
	var flat := " ".join(String(cv.tip_label.text).replace("\n", " ").split(" ", false))
	check(cv.tip_layer.visible and flat.contains(want) and flat.contains("make more, or sign the town charter"), "%s card at %d %s: %s" % [name, sz.x, by, flat])
	var r: Rect2 = cv.tip.get_global_rect()
	check(root.get_visible_rect().encloses(r), "%s card at %d inside the window: %s" % [name, sz.x, r])
	await qa.shot("sw_%s_%d" % [name, sz.x])
	cv._pin_t = 0.0
	cv._hide_tip()
